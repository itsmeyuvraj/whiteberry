package hub

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"strings"
	"sync"
	"time"

	"whiteberry/relay/internal/identity"
	"whiteberry/relay/internal/protocol"
	"whiteberry/relay/internal/store"
	"whiteberry/relay/internal/ws"
)

const (
	authTimeout      = 15 * time.Second
	maxClockSkewMs   = 5 * 60 * 1000 // 5 minutes
	pingCooldownMs   = 1500
)

type client struct {
	pin         string
	conn        *ws.Conn
	lastPingAt  int64
}

// Hub manages authenticated WebSocket sessions, real-time routing, presence, offline queuing,
// group fanout, channel broadcasts, and encrypted blob HTTP endpoints.
type Hub struct {
	store   *store.Store
	mu      sync.RWMutex
	clients map[string]*client
	wg      sync.WaitGroup
	logger  *log.Logger
}

func New(st *store.Store, logger *log.Logger) *Hub {
	if logger == nil {
		logger = log.Default()
	}
	return &Hub{
		store:   st,
		clients: make(map[string]*client),
		logger:  logger,
	}
}

// Wait blocks until all active WebSocket handler goroutines have finished cleanup.
func (h *Hub) Wait() {
	h.wg.Wait()
}

func (h *Hub) OnlineCount() int {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return len(h.clients)
}

func (h *Hub) ServeHTTP() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/health", h.handleHealth)
	mux.HandleFunc("/ws", h.handleWebSocket)
	mux.HandleFunc("/api/blobs", h.handleUploadBlob)
	mux.HandleFunc("/api/blobs/", h.handleDownloadBlob)
	return mux
}

func (h *Hub) handleHealth(w http.ResponseWriter, r *http.Request) {
	identities, queued, channels := h.store.Stats()
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]any{
		"status":      "ok",
		"service":     "whiteberry-relay",
		"storage":     h.store.BackendName(),
		"version":     protocol.ProtocolVersion,
		"online":      h.OnlineCount(),
		"identities":  identities,
		"queued":      queued,
		"channels":    channels,
		"server_time": time.Now().UnixMilli(),
	})
}

func (h *Hub) handleUploadBlob(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	data, err := io.ReadAll(io.LimitReader(r.Body, store.MaxBlobSizeBytes+1))
	if err != nil {
		http.Error(w, "failed reading body", http.StatusBadRequest)
		return
	}
	if len(data) == 0 {
		http.Error(w, "empty blob", http.StatusBadRequest)
		return
	}
	id, err := h.store.SaveBlob(data)
	if err != nil {
		status := http.StatusInternalServerError
		if errors.Is(err, store.ErrBlobTooLarge) {
			status = http.StatusRequestEntityTooLarge
		}
		http.Error(w, err.Error(), status)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusCreated)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"blob_id": id,
		"size":    len(data),
	})
}

func (h *Hub) handleDownloadBlob(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	id := strings.TrimPrefix(r.URL.Path, "/api/blobs/")
	data, err := h.store.LoadBlob(id)
	if err != nil {
		http.Error(w, "blob not found", http.StatusNotFound)
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	_, _ = w.Write(data)
}

func (h *Hub) handleWebSocket(w http.ResponseWriter, r *http.Request) {
	h.wg.Add(1)
	defer h.wg.Done()
	conn, err := ws.Upgrade(w, r)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	defer conn.Close()

	// Step 1: Send Ed25519 challenge nonce.
	nonceBytes := make([]byte, 32)
	if _, err := rand.Read(nonceBytes); err != nil {
		return
	}
	nonce := base64.StdEncoding.EncodeToString(nonceBytes)
	challenge := protocol.WireFrame{
		Version:   protocol.ProtocolVersion,
		ID:        newUUID(),
		Type:      protocol.TypeAuthChallenge,
		Timestamp: time.Now().UnixMilli(),
		Payload: protocol.MustMarshalPayload(protocol.AuthChallengePayload{
			Nonce:      nonce,
			ServerTime: time.Now().UnixMilli(),
		}),
	}
	if err := h.sendFrame(conn, challenge); err != nil {
		return
	}

	// Step 2: Read & validate auth_response.
	authRaw, err := conn.ReadText()
	if err != nil {
		return
	}
	var authFrame protocol.WireFrame
	if err := json.Unmarshal(authRaw, &authFrame); err != nil || authFrame.Type != protocol.TypeAuthResponse {
		h.sendError(conn, protocol.TypeAuthError, "BAD_AUTH_FRAME", "expected auth_response frame")
		return
	}
	var auth protocol.AuthResponsePayload
	if err := json.Unmarshal(authFrame.Payload, &auth); err != nil {
		h.sendError(conn, protocol.TypeAuthError, "BAD_AUTH_PAYLOAD", "invalid auth_response payload")
		return
	}
	auth.PIN = strings.ToUpper(strings.TrimSpace(auth.PIN))
	if !identity.IsValidPIN(auth.PIN) {
		h.sendError(conn, protocol.TypeAuthError, "INVALID_PIN", "PIN must be 8 uppercase hexadecimal characters")
		return
	}
	if auth.Nonce != nonce {
		h.sendError(conn, protocol.TypeAuthError, "BAD_NONCE", "challenge nonce mismatch")
		return
	}
	nowMs := time.Now().UnixMilli()
	if abs64(nowMs-auth.Timestamp) > maxClockSkewMs {
		h.sendError(conn, protocol.TypeAuthError, "CLOCK_SKEW", "timestamp outside allowed window")
		return
	}
	ok, err := identity.VerifyAuthSignature(auth.PIN, nonce, auth.Timestamp, auth.SigningPubKey, auth.Signature)
	if err != nil || !ok {
		h.sendError(conn, protocol.TypeAuthError, "BAD_SIGNATURE", "Ed25519 challenge signature verification failed")
		return
	}

	rec, err := h.store.RegisterOrVerify(auth)
	if err != nil {
		if errors.Is(err, store.ErrKeyMismatch) {
			h.sendError(conn, protocol.TypeAuthError, "KEY_MISMATCH", "hardware PIN is already bound to a different Ed25519 signing key")
			return
		}
		h.sendError(conn, protocol.TypeAuthError, "STORE_ERROR", err.Error())
		return
	}

	// Register live session (evicting older session for same PIN).
	c := &client{pin: rec.PIN, conn: conn}
	h.mu.Lock()
	if old, exists := h.clients[rec.PIN]; exists {
		_ = old.conn.Close()
	}
	h.clients[rec.PIN] = c
	h.mu.Unlock()
	defer h.unregister(c)

	// Drain offline queued frames.
	queued := h.store.DrainQueue(rec.PIN)
	onlineContacts := h.snapshotOnlineContacts(rec.PIN)

	_ = h.sendFrame(conn, protocol.WireFrame{
		Version:   protocol.ProtocolVersion,
		ID:        newUUID(),
		Type:      protocol.TypeAuthOK,
		To:        rec.PIN,
		Timestamp: time.Now().UnixMilli(),
		Payload: protocol.MustMarshalPayload(protocol.AuthOKPayload{
			PIN:            rec.PIN,
			QueuedCount:    len(queued),
			OnlineContacts: onlineContacts,
			ServerTime:     time.Now().UnixMilli(),
		}),
	})

	for _, qf := range queued {
		_ = h.sendFrame(conn, qf)
	}

	// Notify contacts that this PIN is now online.
	h.broadcastPresence(rec, true)

	// Keep WebSocket sessions alive across Cloud Run / load balancer idle timeouts.
	doneKeepalive := make(chan struct{})
	defer close(doneKeepalive)
	go func() {
		ticker := time.NewTicker(45 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-doneKeepalive:
				return
			case <-ticker.C:
				if err := conn.WriteFrame(ws.OpPing, nil, false); err != nil {
					return
				}
			}
		}
	}()

	// Step 3: Read & route frames.
	for {
		raw, err := conn.ReadText()
		if err != nil {
			return
		}
		var frame protocol.WireFrame
		if err := json.Unmarshal(raw, &frame); err != nil {
			h.sendError(conn, protocol.TypeError, "BAD_JSON", "malformed JSON frame")
			continue
		}
		// Never trust client-supplied `from` — enforce authenticated hardware PIN.
		frame.From = c.pin
		frame.Version = protocol.ProtocolVersion
		if frame.ID == "" {
			frame.ID = newUUID()
		}
		if frame.Timestamp == 0 {
			frame.Timestamp = time.Now().UnixMilli()
		}
		frame.To = strings.ToUpper(strings.TrimSpace(frame.To))
		h.routeFrame(c, frame)
	}
}

func (h *Hub) unregister(c *client) {
	h.mu.Lock()
	cur, ok := h.clients[c.pin]
	if ok && cur == c {
		delete(h.clients, c.pin)
	}
	h.mu.Unlock()
	if ok && cur == c {
		h.store.TouchLastSeen(c.pin)
		if rec, exists := h.store.GetIdentity(c.pin); exists {
			h.broadcastPresence(rec, false)
		}
	}
}

func (h *Hub) routeFrame(sender *client, frame protocol.WireFrame) {
	switch frame.Type {
	case protocol.TypeLookupPIN:
		var req protocol.LookupPINPayload
		_ = json.Unmarshal(frame.Payload, &req)
		target := strings.ToUpper(strings.TrimSpace(req.PIN))
		rec, found := h.store.GetIdentity(target)
		var profile *protocol.PresencePayload
		if found {
			p := h.presenceFromRecord(rec, h.isOnline(target))
			profile = &p
		}
		_ = h.sendFrame(sender.conn, protocol.WireFrame{
			Version:   protocol.ProtocolVersion,
			ID:        frame.ID,
			Type:      protocol.TypeLookupResult,
			To:        sender.pin,
			Timestamp: time.Now().UnixMilli(),
			Payload: protocol.MustMarshalPayload(protocol.LookupResultPayload{
				Found:   found,
				PIN:     target,
				Profile: profile,
			}),
		})

	case protocol.TypeProfileUpdate:
		var p protocol.PresencePayload
		if err := json.Unmarshal(frame.Payload, &p); err != nil {
			return
		}
		if rec, err := h.store.UpdateProfile(sender.pin, p); err == nil {
			h.broadcastPresence(rec, true)
		}

	case protocol.TypeContactInvite, protocol.TypeContactResponse:
		if !identity.IsValidPIN(frame.To) {
			h.sendError(sender.conn, protocol.TypeError, "INVALID_PIN", "recipient PIN must be 8 hex chars")
			return
		}
		if frame.Type == protocol.TypeContactResponse {
			var resp struct {
				Accepted bool `json:"accepted"`
			}
			if err := json.Unmarshal(frame.Payload, &resp); err == nil && resp.Accepted {
				h.store.AddContactLink(sender.pin, frame.To)
			}
		}
		h.deliverOrQueue(frame.To, frame)

	case protocol.TypePingPong:
		now := time.Now().UnixMilli()
		if now-sender.lastPingAt < pingCooldownMs {
			h.sendError(sender.conn, protocol.TypeError, "PING_COOLDOWN", "wait before sending another PING!!!")
			return
		}
		sender.lastPingAt = now
		if !identity.IsValidPIN(frame.To) {
			return
		}
		h.deliverOrQueue(frame.To, frame)
		// Acknowledge sent to relay.
		h.sendSentAck(sender.conn, frame.ID, frame.To)

	case protocol.TypeMessage, protocol.TypeRetract, protocol.TypeEdit:
		if !identity.IsValidPIN(frame.To) {
			h.sendError(sender.conn, protocol.TypeError, "INVALID_PIN", "recipient PIN must be 8 hex chars")
			return
		}
		h.deliverOrQueue(frame.To, frame)
		if frame.Type == protocol.TypeMessage {
			h.sendSentAck(sender.conn, frame.ID, frame.To)
		}

	case protocol.TypeReceipt, protocol.TypeTyping:
		if !identity.IsValidPIN(frame.To) {
			return
		}
		if frame.Type == protocol.TypeReceipt {
			h.deliverOrQueue(frame.To, frame)
		} else {
			// Ephemeral typing indicator: live only.
			h.deliverLive(frame.To, frame)
		}

	case protocol.TypeGroupSync:
		var gs protocol.GroupSyncPayload
		if err := json.Unmarshal(frame.Payload, &gs); err != nil {
			return
		}
		for _, member := range gs.MemberPINs {
			m := strings.ToUpper(strings.TrimSpace(member))
			if m == sender.pin || !identity.IsValidPIN(m) {
				continue
			}
			fwd := frame
			fwd.To = m
			h.deliverOrQueue(m, fwd)
		}

	case protocol.TypeChannelPost:
		var cp protocol.ChannelPostPayload
		if err := json.Unmarshal(frame.Payload, &cp); err != nil {
			return
		}
		chPIN := strings.ToUpper(strings.TrimSpace(cp.ChannelPIN))
		if !identity.IsValidChannelPIN(chPIN) {
			return
		}
		if cp.Action == "create" {
			h.store.UpsertChannel(chPIN, cp.ChannelName, sender.pin)
		}
		for _, sub := range h.store.GetChannelSubscribers(chPIN) {
			if sub == sender.pin {
				continue
			}
			fwd := frame
			fwd.To = sub
			h.deliverOrQueue(sub, fwd)
		}

	case protocol.TypeChannelSubscribe:
		var cs protocol.ChannelSubscribePayload
		if err := json.Unmarshal(frame.Payload, &cs); err != nil {
			return
		}
		h.store.SetChannelSubscription(strings.ToUpper(cs.ChannelPIN), sender.pin, cs.Subscribe)

	case protocol.TypeChannelComment:
		var cc protocol.ChannelCommentPayload
		if err := json.Unmarshal(frame.Payload, &cc); err != nil {
			return
		}
		for _, sub := range h.store.GetChannelSubscribers(strings.ToUpper(cc.ChannelPIN)) {
			if sub == sender.pin {
				continue
			}
			fwd := frame
			fwd.To = sub
			h.deliverOrQueue(sub, fwd)
		}

	case protocol.TypeFeedEvent:
		for _, peer := range h.store.GetContacts(sender.pin) {
			fwd := frame
			fwd.To = peer
			h.deliverOrQueue(peer, fwd)
		}
	}
}

func (h *Hub) deliverOrQueue(toPIN string, frame protocol.WireFrame) {
	if h.deliverLive(toPIN, frame) {
		return
	}
	h.store.EnqueueFrame(toPIN, frame)
}

func (h *Hub) deliverLive(toPIN string, frame protocol.WireFrame) bool {
	h.mu.RLock()
	target, ok := h.clients[toPIN]
	h.mu.RUnlock()
	if !ok {
		return false
	}
	return h.sendFrame(target.conn, frame) == nil
}

func (h *Hub) sendSentAck(conn *ws.Conn, msgID, recipientPIN string) {
	_ = h.sendFrame(conn, protocol.WireFrame{
		Version:   protocol.ProtocolVersion,
		ID:        newUUID(),
		Type:      protocol.TypeReceipt,
		From:      recipientPIN,
		Timestamp: time.Now().UnixMilli(),
		Payload: protocol.MustMarshalPayload(protocol.ReceiptPayload{
			MessageID: msgID,
			Status:    "sent",
		}),
	})
}

func (h *Hub) broadcastPresence(rec *store.IdentityRecord, online bool) {
	p := h.presenceFromRecord(rec, online)
	frame := protocol.WireFrame{
		Version:   protocol.ProtocolVersion,
		ID:        newUUID(),
		Type:      protocol.TypePresence,
		From:      rec.PIN,
		Timestamp: time.Now().UnixMilli(),
		Payload:   protocol.MustMarshalPayload(p),
	}
	for _, peer := range h.store.GetContacts(rec.PIN) {
		h.deliverLive(peer, frame)
	}
}

func (h *Hub) snapshotOnlineContacts(pin string) []protocol.PresencePayload {
	contacts := h.store.GetContacts(pin)
	out := make([]protocol.PresencePayload, 0, len(contacts))
	for _, peer := range contacts {
		if rec, ok := h.store.GetIdentity(peer); ok {
			out = append(out, h.presenceFromRecord(rec, h.isOnline(peer)))
		}
	}
	return out
}

func (h *Hub) presenceFromRecord(rec *store.IdentityRecord, online bool) protocol.PresencePayload {
	return protocol.PresencePayload{
		PIN:             rec.PIN,
		DisplayName:     rec.DisplayName,
		StatusMessage:   rec.StatusMessage,
		Availability:    rec.Availability,
		NowPlaying:      rec.NowPlaying,
		AvatarDigest:    rec.AvatarDigest,
		SigningPubKey:   rec.SigningPubKey,
		AgreementPubKey: rec.AgreementPubKey,
		Online:          online,
		LastSeen:        rec.LastSeen,
	}
}

func (h *Hub) isOnline(pin string) bool {
	h.mu.RLock()
	_, ok := h.clients[pin]
	h.mu.RUnlock()
	return ok
}

func (h *Hub) sendFrame(conn *ws.Conn, frame protocol.WireFrame) error {
	b, err := json.Marshal(frame)
	if err != nil {
		return err
	}
	return conn.WriteText(b)
}

func (h *Hub) sendError(conn *ws.Conn, frameType, code, msg string) {
	_ = h.sendFrame(conn, protocol.WireFrame{
		Version:   protocol.ProtocolVersion,
		ID:        newUUID(),
		Type:      frameType,
		Timestamp: time.Now().UnixMilli(),
		Payload: protocol.MustMarshalPayload(protocol.ErrorPayload{
			Code:    code,
			Message: msg,
		}),
	})
}

func newUUID() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	h := hex.EncodeToString(b)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}

func abs64(v int64) int64 {
	if v < 0 {
		return -v
	}
	return v
}
