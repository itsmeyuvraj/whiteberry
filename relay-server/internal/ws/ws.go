package ws

import (
	"bufio"
	"crypto/sha1"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
)

const (
	wsGUID          = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
	OpContinuation  = 0x0
	OpText          = 0x1
	OpBinary        = 0x2
	OpClose         = 0x8
	OpPing          = 0x9
	OpPong          = 0xA
	maxFramePayload = 4 << 20 // 4 MiB max control/message frame
)

// Conn is a minimal, thread-safe RFC 6455 WebSocket connection built purely on Go stdlib.
type Conn struct {
	raw     net.Conn
	br      *bufio.Reader
	writeMu sync.Mutex
	closed  bool
	closeMu sync.Mutex
}

// Upgrade performs an HTTP/1.1 WebSocket upgrade handshake.
func Upgrade(w http.ResponseWriter, r *http.Request) (*Conn, error) {
	if !headerContains(r.Header.Get("Connection"), "upgrade") ||
		!strings.EqualFold(r.Header.Get("Upgrade"), "websocket") {
		return nil, errors.New("not a websocket upgrade request")
	}
	key := strings.TrimSpace(r.Header.Get("Sec-WebSocket-Key"))
	if key == "" {
		return nil, errors.New("missing Sec-WebSocket-Key")
	}
	hj, ok := w.(http.Hijacker)
	if !ok {
		return nil, errors.New("server does not support hijacking")
	}
	conn, bufrw, err := hj.Hijack()
	if err != nil {
		return nil, fmt.Errorf("hijack failed: %w", err)
	}

	h := sha1.New()
	h.Write([]byte(key + wsGUID))
	accept := base64.StdEncoding.EncodeToString(h.Sum(nil))

	resp := "HTTP/1.1 101 Switching Protocols\r\n" +
		"Upgrade: websocket\r\n" +
		"Connection: Upgrade\r\n" +
		"Sec-WebSocket-Accept: " + accept + "\r\n\r\n"

	if _, err := bufrw.WriteString(resp); err != nil {
		_ = conn.Close()
		return nil, err
	}
	if err := bufrw.Flush(); err != nil {
		_ = conn.Close()
		return nil, err
	}
	return &Conn{raw: conn, br: bufrw.Reader}, nil
}

// Dial connects to a ws:// endpoint as a WebSocket client (used by tests & CLI tools).
func Dial(rawURL string, key string) (*Conn, error) {
	// Expects host:port path parsed from ws://host:port/path
	trimmed := strings.TrimPrefix(rawURL, "ws://")
	hostPort := trimmed
	path := "/"
	if idx := strings.IndexByte(trimmed, '/'); idx >= 0 {
		hostPort = trimmed[:idx]
		path = trimmed[idx:]
	}
	conn, err := net.DialTimeout("tcp", hostPort, 5*time.Second)
	if err != nil {
		return nil, err
	}
	if key == "" {
		key = base64.StdEncoding.EncodeToString([]byte("bbmsilicon16byte"))
	}
	req := fmt.Sprintf("GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n",
		path, hostPort, key)
	if _, err := conn.Write([]byte(req)); err != nil {
		_ = conn.Close()
		return nil, err
	}
	br := bufio.NewReader(conn)
	statusLine, err := br.ReadString('\n')
	if err != nil {
		_ = conn.Close()
		return nil, err
	}
	if !strings.Contains(statusLine, "101") {
		_ = conn.Close()
		return nil, fmt.Errorf("unexpected handshake status: %s", strings.TrimSpace(statusLine))
	}
	for {
		line, err := br.ReadString('\n')
		if err != nil {
			_ = conn.Close()
			return nil, err
		}
		if line == "\r\n" || line == "\n" {
			break
		}
	}
	return &Conn{raw: conn, br: br}, nil
}

// ReadText reads the next complete UTF-8 text message, automatically replying to Ping frames.
func (c *Conn) ReadText() ([]byte, error) {
	var msg []byte
	var assembling bool
	for {
		fin, opcode, payload, err := c.readFrame()
		if err != nil {
			return nil, err
		}
		switch opcode {
		case OpPing:
			_ = c.WriteFrame(OpPong, payload, false)
		case OpPong:
			continue
		case OpClose:
			return nil, io.EOF
		case OpText:
			msg = append(msg[:0], payload...)
			if fin {
				return msg, nil
			}
			assembling = true
		case OpContinuation:
			if !assembling {
				continue
			}
			if len(msg)+len(payload) > maxFramePayload {
				return nil, errors.New("fragmented frame exceeds limit")
			}
			msg = append(msg, payload...)
			if fin {
				return msg, nil
			}
		default:
			if fin && opcode == OpBinary {
				return payload, nil
			}
		}
	}
}

func (c *Conn) readFrame() (bool, byte, []byte, error) {
	var hdr [2]byte
	if _, err := io.ReadFull(c.br, hdr[:]); err != nil {
		return false, 0, nil, err
	}
	fin := hdr[0]&0x80 != 0
	opcode := hdr[0] & 0x0F
	masked := hdr[1]&0x80 != 0
	length := uint64(hdr[1] & 0x7F)

	switch length {
	case 126:
		var ext [2]byte
		if _, err := io.ReadFull(c.br, ext[:]); err != nil {
			return false, 0, nil, err
		}
		length = uint64(binary.BigEndian.Uint16(ext[:]))
	case 127:
		var ext [8]byte
		if _, err := io.ReadFull(c.br, ext[:]); err != nil {
			return false, 0, nil, err
		}
		length = binary.BigEndian.Uint64(ext[:])
	}
	if length > maxFramePayload {
		return false, 0, nil, errors.New("websocket frame too large")
	}

	var maskKey [4]byte
	if masked {
		if _, err := io.ReadFull(c.br, maskKey[:]); err != nil {
			return false, 0, nil, err
		}
	}

	payload := make([]byte, length)
	if _, err := io.ReadFull(c.br, payload); err != nil {
		return false, 0, nil, err
	}
	if masked {
		for i := range payload {
			payload[i] ^= maskKey[i%4]
		}
	}
	return fin, opcode, payload, nil
}

// WriteText sends an unmasked server text frame.
func (c *Conn) WriteText(data []byte) error {
	return c.WriteFrame(OpText, data, false)
}

// WriteClientText sends a masked client text frame (required by RFC 6455 for clients).
func (c *Conn) WriteClientText(data []byte) error {
	return c.WriteFrame(OpText, data, true)
}

// WriteFrame writes a single WebSocket frame safely under a mutex.
func (c *Conn) WriteFrame(opcode byte, payload []byte, mask bool) error {
	c.writeMu.Lock()
	defer c.writeMu.Unlock()

	var header []byte
	header = append(header, 0x80|opcode)
	maskBit := byte(0)
	if mask {
		maskBit = 0x80
	}
	n := len(payload)
	switch {
	case n <= 125:
		header = append(header, maskBit|byte(n))
	case n <= 65535:
		header = append(header, maskBit|126, byte(n>>8), byte(n))
	default:
		header = append(header, maskBit|127)
		var ext [8]byte
		binary.BigEndian.PutUint64(ext[:], uint64(n))
		header = append(header, ext[:]...)
	}

	out := payload
	if mask {
		maskKey := [4]byte{0x42, 0x4D, 0x53, 0x49}
		header = append(header, maskKey[:]...)
		out = make([]byte, n)
		for i := 0; i < n; i++ {
			out[i] = payload[i] ^ maskKey[i%4]
		}
	}

	_ = c.raw.SetWriteDeadline(time.Now().Add(10 * time.Second))
	if _, err := c.raw.Write(header); err != nil {
		return err
	}
	if len(out) > 0 {
		if _, err := c.raw.Write(out); err != nil {
			return err
		}
	}
	return nil
}

// Close sends a close frame and closes the underlying socket.
func (c *Conn) Close() error {
	c.closeMu.Lock()
	if c.closed {
		c.closeMu.Unlock()
		return nil
	}
	c.closed = true
	c.closeMu.Unlock()
	_ = c.WriteFrame(OpClose, nil, false)
	return c.raw.Close()
}

func headerContains(header, target string) bool {
	for _, part := range strings.Split(header, ",") {
		if strings.EqualFold(strings.TrimSpace(part), target) {
			return true
		}
	}
	return false
}
