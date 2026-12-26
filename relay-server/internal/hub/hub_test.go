package hub

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"bbmsilicon/relay/internal/identity"
	"bbmsilicon/relay/internal/protocol"
	"bbmsilicon/relay/internal/store"
	"bbmsilicon/relay/internal/ws"
)

type testClient struct {
	pin     string
	name    string
	pub     ed25519.PublicKey
	priv    ed25519.PrivateKey
	conn    *ws.Conn
}

func newTestClient(t *testing.T, rawHW, name string) *testClient {
	t.Helper()
	pin, _, err := identity.DerivePIN(rawHW)
	if err != nil {
		t.Fatalf("derive pin: %v", err)
	}
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("keygen: %v", err)
	}
	return &testClient{pin: pin, name: name, pub: pub, priv: priv}
}

func (tc *testClient) connectAndAuth(t *testing.T, srvURL string, expectErrCode string) (*ws.Conn, protocol.AuthOKPayload) {
	t.Helper()
	wsURL := "ws://" + strings.TrimPrefix(srvURL, "http://") + "/ws"
	conn, err := ws.Dial(wsURL, "")
	if err != nil {
		t.Fatalf("dial %s: %v", wsURL, err)
	}
	raw, err := conn.ReadText()
	if err != nil {
		t.Fatalf("read challenge: %v", err)
	}
	var chFrame protocol.WireFrame
	if err := json.Unmarshal(raw, &chFrame); err != nil || chFrame.Type != protocol.TypeAuthChallenge {
		t.Fatalf("expected auth_challenge, got: %s", string(raw))
	}
	var ch protocol.AuthChallengePayload
	_ = json.Unmarshal(chFrame.Payload, &ch)

	ts := time.Now().UnixMilli()
	transcript := fmt.Sprintf("BBM-AUTH-v1|%s|%s|%d", tc.pin, ch.Nonce, ts)
	sig := ed25519.Sign(tc.priv, []byte(transcript))

	respFrame := protocol.WireFrame{
		Version:   protocol.ProtocolVersion,
		ID:        newUUID(),
		Type:      protocol.TypeAuthResponse,
		Timestamp: ts,
		Payload: protocol.MustMarshalPayload(protocol.AuthResponsePayload{
			PIN:             tc.pin,
			DisplayName:     tc.name,
			StatusMessage:   "Testing BBM Silicon",
			Availability:    "available",
			SigningPubKey:   base64.StdEncoding.EncodeToString(tc.pub),
			AgreementPubKey: base64.StdEncoding.EncodeToString(tc.pub),
			Nonce:           ch.Nonce,
			Signature:       base64.StdEncoding.EncodeToString(sig),
			Timestamp:       ts,
		}),
	}
	b, _ := json.Marshal(respFrame)
	if err := conn.WriteClientText(b); err != nil {
		t.Fatalf("write auth_response: %v", err)
	}

	replyRaw, err := conn.ReadText()
	if err != nil {
		t.Fatalf("read auth reply: %v", err)
	}
	var reply protocol.WireFrame
	if err := json.Unmarshal(replyRaw, &reply); err != nil {
		t.Fatalf("parse auth reply: %v", err)
	}
	if expectErrCode != "" {
		if reply.Type != protocol.TypeAuthError {
			t.Fatalf("expected auth_error %s, got %s", expectErrCode, reply.Type)
		}
		var e protocol.ErrorPayload
		_ = json.Unmarshal(reply.Payload, &e)
		if e.Code != expectErrCode {
			t.Fatalf("expected error code %s, got %s (%s)", expectErrCode, e.Code, e.Message)
		}
		_ = conn.Close()
		return nil, protocol.AuthOKPayload{}
	}
	if reply.Type != protocol.TypeAuthOK {
		t.Fatalf("expected auth_ok, got %s (%s)", reply.Type, string(reply.Payload))
	}
	var okPayload protocol.AuthOKPayload
	_ = json.Unmarshal(reply.Payload, &okPayload)
	tc.conn = conn
	return conn, okPayload
}

func sendJSON(t *testing.T, conn *ws.Conn, frame protocol.WireFrame) {
	t.Helper()
	b, err := json.Marshal(frame)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	if err := conn.WriteClientText(b); err != nil {
		t.Fatalf("write frame: %v", err)
	}
}

func readFrameOfType(t *testing.T, conn *ws.Conn, wantType string) protocol.WireFrame {
	t.Helper()
	for i := 0; i < 10; i++ {
		raw, err := conn.ReadText()
		if err != nil {
			t.Fatalf("read frame (want %s): %v", wantType, err)
		}
		var f protocol.WireFrame
		if err := json.Unmarshal(raw, &f); err != nil {
			t.Fatalf("unmarshal frame: %v", err)
		}
		if f.Type == wantType {
			return f
		}
	}
	t.Fatalf("did not receive frame of type %s", wantType)
	return protocol.WireFrame{}
}

func TestSharedTestVectors(t *testing.T) {
	path := filepath.Join("..", "..", "..", "protocol", "test-vectors.json")
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read vectors: %v", err)
	}
	var doc struct {
		Salt    string `json:"salt"`
		Info    string `json:"info"`
		Vectors []struct {
			Name                string `json:"name"`
			RawHardwareID       string `json:"raw_hardware_id"`
			ExpectedPIN         string `json:"expected_pin"`
			ExpectedFingerprint string `json:"expected_fingerprint"`
		} `json:"vectors"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatalf("parse vectors: %v", err)
	}
	if doc.Salt != identity.PINSalt || doc.Info != identity.PINInfo {
		t.Fatalf("salt/info mismatch with spec")
	}
	for _, v := range doc.Vectors {
		pin, fp, err := identity.DerivePIN(v.RawHardwareID)
		if err != nil {
			t.Fatalf("%s: %v", v.Name, err)
		}
		if pin != v.ExpectedPIN || fp != v.ExpectedFingerprint {
			t.Fatalf("%s: got (%s, %s), want (%s, %s)", v.Name, pin, fp, v.ExpectedPIN, v.ExpectedFingerprint)
		}
	}
}

func TestRelayFullBBMWorkflow(t *testing.T) {
	st, err := store.New(t.TempDir(), false)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	h := New(st, log.New(io.Discard, "", 0))
	srv := httptest.NewServer(h.ServeHTTP())
	defer srv.Close()

	alice := newTestClient(t, "C02YW1ABMD6R", "Alice")
	bob := newTestClient(t, "F2LXY9K3M1Q0", "Bob")
	impostor := newTestClient(t, "C02YW1ABMD6R", "EvilAlice") // Same serial, different keypair!

	aliceConn, _ := alice.connectAndAuth(t, srv.URL, "")
	defer aliceConn.Close()
	bobConn, _ := bob.connectAndAuth(t, srv.URL, "")
	defer bobConn.Close()

	// Anti-spoofing: impostor claiming Alice's PIN must be rejected with KEY_MISMATCH.
	impostor.connectAndAuth(t, srv.URL, "KEY_MISMATCH")

	// Invite -> Accept.
	sendJSON(t, aliceConn, protocol.WireFrame{
		ID:      "inv-1",
		Type:    protocol.TypeContactInvite,
		To:      bob.pin,
		Payload: protocol.MustMarshalPayload(map[string]string{"message": "Hey Bob, add me on BBM!"}),
	})
	inv := readFrameOfType(t, bobConn, protocol.TypeContactInvite)
	if inv.From != alice.pin {
		t.Fatalf("expected invite from %s, got %s", alice.pin, inv.From)
	}

	sendJSON(t, bobConn, protocol.WireFrame{
		ID:      "acc-1",
		Type:    protocol.TypeContactResponse,
		To:      alice.pin,
		Payload: protocol.MustMarshalPayload(map[string]any{"accepted": true}),
	})
	_ = readFrameOfType(t, aliceConn, protocol.TypeContactResponse)

	// Spoofed `from` header must be overwritten by relay with authenticated sender PIN.
	sendJSON(t, aliceConn, protocol.WireFrame{
		ID:      "msg-1",
		Type:    protocol.TypeMessage,
		From:    "DEADBEEF",
		To:      bob.pin,
		Payload: protocol.MustMarshalPayload(map[string]string{"ciphertext": "opaque-e2ee-payload"}),
	})
	gotMsg := readFrameOfType(t, bobConn, protocol.TypeMessage)
	if gotMsg.From != alice.pin {
		t.Fatalf("relay failed to overwrite spoofed from header: got %s", gotMsg.From)
	}
	sentAck := readFrameOfType(t, aliceConn, protocol.TypeReceipt)
	var ack protocol.ReceiptPayload
	_ = json.Unmarshal(sentAck.Payload, &ack)
	if ack.MessageID != "msg-1" || ack.Status != "sent" {
		t.Fatalf("unexpected sent ack: %+v", ack)
	}

	// PING!!! delivery + cooldown check.
	sendJSON(t, aliceConn, protocol.WireFrame{
		ID:   "ping-1",
		Type: protocol.TypePingPong,
		To:   bob.pin,
	})
	_ = readFrameOfType(t, bobConn, protocol.TypePingPong)
	sendJSON(t, aliceConn, protocol.WireFrame{
		ID:   "ping-2",
		Type: protocol.TypePingPong,
		To:   bob.pin,
	})
	cdErr := readFrameOfType(t, aliceConn, protocol.TypeError)
	if !strings.Contains(string(cdErr.Payload), "PING_COOLDOWN") {
		t.Fatalf("expected PING_COOLDOWN error, got %s", string(cdErr.Payload))
	}

	// Offline queue: disconnect Bob, send message, reconnect Bob and verify drain.
	_ = bobConn.Close()
	time.Sleep(50 * time.Millisecond)

	sendJSON(t, aliceConn, protocol.WireFrame{
		ID:      "msg-offline",
		Type:    protocol.TypeMessage,
		To:      bob.pin,
		Payload: protocol.MustMarshalPayload(map[string]string{"ciphertext": "stored-while-offline"}),
	})
	_ = readFrameOfType(t, aliceConn, protocol.TypeReceipt)

	bobConn2, okPayload := bob.connectAndAuth(t, srv.URL, "")
	defer bobConn2.Close()
	if okPayload.QueuedCount != 1 {
		t.Fatalf("expected 1 queued message for Bob, got %d", okPayload.QueuedCount)
	}
	drained := readFrameOfType(t, bobConn2, protocol.TypeMessage)
	if drained.ID != "msg-offline" {
		t.Fatalf("expected drained msg-offline, got %s", drained.ID)
	}

	// Channel create, subscribe, post broadcast.
	chPIN := identity.DeriveChannelPIN(alice.pin, "AppleSiliconDevs", "u1")
	sendJSON(t, aliceConn, protocol.WireFrame{
		ID:   "ch-create",
		Type: protocol.TypeChannelPost,
		Payload: protocol.MustMarshalPayload(protocol.ChannelPostPayload{
			ChannelPIN:  chPIN,
			ChannelName: "Apple Silicon Devs",
			Action:      "create",
		}),
	})
	time.Sleep(40 * time.Millisecond)
	sendJSON(t, bobConn2, protocol.WireFrame{
		ID:   "ch-sub",
		Type: protocol.TypeChannelSubscribe,
		Payload: protocol.MustMarshalPayload(protocol.ChannelSubscribePayload{
			ChannelPIN: chPIN,
			Subscribe:  true,
		}),
	})
	time.Sleep(40 * time.Millisecond)
	sendJSON(t, aliceConn, protocol.WireFrame{
		ID:   "ch-post-1",
		Type: protocol.TypeChannelPost,
		Payload: protocol.MustMarshalPayload(protocol.ChannelPostPayload{
			ChannelPIN: chPIN,
			Action:     "post",
			PostID:     "p1",
			Text:       "M4 Max benchmarks are live!",
		}),
	})
	chPost := readFrameOfType(t, bobConn2, protocol.TypeChannelPost)
	if chPost.ID != "ch-post-1" {
		t.Fatalf("expected channel post ch-post-1, got %s", chPost.ID)
	}

	// Encrypted blob upload & download.
	blobBytes := []byte("encrypted-voice-note-aes-256-gcm-ciphertext")
	resp, err := http.Post(srv.URL+"/api/blobs", "application/octet-stream", bytes.NewReader(blobBytes))
	if err != nil {
		t.Fatalf("upload blob: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("upload status %d", resp.StatusCode)
	}
	var up struct {
		BlobID string `json:"blob_id"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&up)
	dl, err := http.Get(srv.URL + "/api/blobs/" + up.BlobID)
	if err != nil {
		t.Fatalf("download blob: %v", err)
	}
	defer dl.Body.Close()
	gotBytes, _ := io.ReadAll(dl.Body)
	if !bytes.Equal(gotBytes, blobBytes) {
		t.Fatalf("blob mismatch")
	}

	// Health endpoint.
	hResp, err := http.Get(srv.URL + "/health")
	if err != nil {
		t.Fatalf("health: %v", err)
	}
	defer hResp.Body.Close()
	if hResp.StatusCode != http.StatusOK {
		t.Fatalf("health status %d", hResp.StatusCode)
	}
	_ = aliceConn.Close()
	_ = bobConn2.Close()
	h.Wait()
}
