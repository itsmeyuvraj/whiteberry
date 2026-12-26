package store

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"sync"
	"time"

	"whiteberry/relay/internal/protocol"
)

const (
	MaxOfflineQueuePerPIN = 500
	MaxBlobSizeBytes      = 25 << 20 // 25 MiB encrypted blob
)

var (
	ErrKeyMismatch  = errors.New("signing public key does not match registered hardware PIN")
	ErrBlobNotFound = errors.New("blob not found")
	ErrBlobTooLarge = errors.New("blob exceeds max allowed size")
)

type IdentityRecord struct {
	PIN             string `json:"pin"`
	DisplayName     string `json:"display_name"`
	StatusMessage   string `json:"status_message"`
	Availability    string `json:"availability"`
	NowPlaying      string `json:"now_playing,omitempty"`
	AvatarDigest    string `json:"avatar_digest,omitempty"`
	SigningPubKey   string `json:"signing_pub_key"`
	AgreementPubKey string `json:"agreement_pub_key"`
	RegisteredAt    int64  `json:"registered_at"`
	LastSeen        int64  `json:"last_seen"`
}

type ChannelRecord struct {
	ChannelPIN  string          `json:"channel_pin"`
	Name        string          `json:"name"`
	OwnerPIN    string          `json:"owner_pin"`
	Subscribers map[string]bool `json:"subscribers"`
	CreatedAt   int64           `json:"created_at"`
}

type PersistedState struct {
	Identities map[string]*IdentityRecord      `json:"identities"`
	Queues     map[string][]protocol.WireFrame `json:"queues"`
	Channels   map[string]*ChannelRecord       `json:"channels"`
	Contacts   map[string]map[string]bool      `json:"contacts"` // ownerPIN -> peerPIN -> true
}

// Store provides thread-safe persistent storage for PIN bindings, offline queues, channels, and encrypted blobs.
// When configured with a FirestoreConfig (e.g. on Google Cloud Run), state hydrates on startup and writes through
// to Firestore Enterprise collections; otherwise it persists atomically to dataDir/state.json.
type Store struct {
	mu               sync.RWMutex
	dataDir          string
	statePath        string
	blobDir          string
	allowKeyRotation bool
	fs               *firestoreClient
	state            PersistedState
}

func New(dataDir string, allowKeyRotation bool) (*Store, error) {
	return NewWithFirestore(dataDir, allowKeyRotation, nil)
}

func NewWithFirestore(dataDir string, allowKeyRotation bool, fsCfg *FirestoreConfig) (*Store, error) {
	blobDir := filepath.Join(dataDir, "blobs")
	if err := os.MkdirAll(blobDir, 0o700); err != nil {
		return nil, fmt.Errorf("create blob dir: %w", err)
	}
	s := &Store{
		dataDir:          dataDir,
		statePath:        filepath.Join(dataDir, "state.json"),
		blobDir:          blobDir,
		allowKeyRotation: allowKeyRotation,
		state: PersistedState{
			Identities: make(map[string]*IdentityRecord),
			Queues:     make(map[string][]protocol.WireFrame),
			Channels:   make(map[string]*ChannelRecord),
			Contacts:   make(map[string]map[string]bool),
		},
	}
	if fsCfg != nil && fsCfg.ProjectID != "" && fsCfg.DatabaseID != "" {
		client, err := newFirestoreClient(*fsCfg)
		if err != nil {
			return nil, fmt.Errorf("init firestore client: %w", err)
		}
		s.fs = client
		if err := s.hydrateFromFirestore(); err != nil {
			return nil, fmt.Errorf("hydrate from firestore: %w", err)
		}
		return s, nil
	}
	if err := s.loadLocked(); err != nil {
		return nil, err
	}
	return s, nil
}

// BackendName reports which persistence backend is active ("firestore" or "local").
func (s *Store) BackendName() string {
	if s.fs != nil {
		return "firestore"
	}
	return "local"
}

func (s *Store) hydrateFromFirestore() error {
	identDocs, err := s.fs.listJSONDocs("wb_identities")
	if err != nil {
		return err
	}
	for id, raw := range identDocs {
		var rec IdentityRecord
		if err := json.Unmarshal([]byte(raw), &rec); err == nil {
			s.state.Identities[id] = &rec
		}
	}

	queueDocs, err := s.fs.listJSONDocs("wb_queues")
	if err != nil {
		return err
	}
	for id, raw := range queueDocs {
		var q []protocol.WireFrame
		if err := json.Unmarshal([]byte(raw), &q); err == nil && len(q) > 0 {
			s.state.Queues[id] = q
		}
	}

	channelDocs, err := s.fs.listJSONDocs("wb_channels")
	if err != nil {
		return err
	}
	for id, raw := range channelDocs {
		var ch ChannelRecord
		if err := json.Unmarshal([]byte(raw), &ch); err == nil {
			s.state.Channels[id] = &ch
		}
	}

	contactDocs, err := s.fs.listJSONDocs("wb_contacts")
	if err != nil {
		return err
	}
	for id, raw := range contactDocs {
		var m map[string]bool
		if err := json.Unmarshal([]byte(raw), &m); err == nil {
			s.state.Contacts[id] = m
		}
	}
	return nil
}

func (s *Store) loadLocked() error {
	raw, err := os.ReadFile(s.statePath)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("read state: %w", err)
	}
	if err := json.Unmarshal(raw, &s.state); err != nil {
		return fmt.Errorf("parse state: %w", err)
	}
	if s.state.Identities == nil {
		s.state.Identities = make(map[string]*IdentityRecord)
	}
	if s.state.Queues == nil {
		s.state.Queues = make(map[string][]protocol.WireFrame)
	}
	if s.state.Channels == nil {
		s.state.Channels = make(map[string]*ChannelRecord)
	}
	if s.state.Contacts == nil {
		s.state.Contacts = make(map[string]map[string]bool)
	}
	return nil
}

func (s *Store) saveLocked() error {
	if s.fs != nil {
		return nil // Firestore backend uses per-document write-through helpers.
	}
	data, err := json.MarshalIndent(s.state, "", "  ")
	if err != nil {
		return err
	}
	tmp := s.statePath + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, s.statePath)
}

func (s *Store) fsWrite(collection, docID string, v any) {
	if s.fs == nil {
		return
	}
	if err := s.fs.putJSONDoc(collection, docID, v); err != nil {
		log.Printf("[store] firestore write %s/%s failed: %v", collection, docID, err)
	}
}

func (s *Store) fsDelete(collection, docID string) {
	if s.fs == nil {
		return
	}
	if err := s.fs.deleteDoc(collection, docID); err != nil {
		log.Printf("[store] firestore delete %s/%s failed: %v", collection, docID, err)
	}
}

// RegisterOrVerify binds a hardware PIN to its Ed25519 signing key on first use (TOFU)
// and rejects mismatched keys to prevent remote PIN spoofing.
func (s *Store) RegisterOrVerify(auth protocol.AuthResponsePayload) (*IdentityRecord, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	now := time.Now().UnixMilli()
	rec, exists := s.state.Identities[auth.PIN]
	if exists {
		if rec.SigningPubKey != auth.SigningPubKey {
			if !(s.allowKeyRotation && auth.KeyRotation) {
				return nil, ErrKeyMismatch
			}
			rec.SigningPubKey = auth.SigningPubKey
			rec.AgreementPubKey = auth.AgreementPubKey
		}
		if auth.DisplayName != "" {
			rec.DisplayName = auth.DisplayName
		}
		rec.StatusMessage = auth.StatusMessage
		if auth.Availability != "" {
			rec.Availability = auth.Availability
		}
		rec.NowPlaying = auth.NowPlaying
		rec.AvatarDigest = auth.AvatarDigest
		rec.LastSeen = now
	} else {
		availability := auth.Availability
		if availability == "" {
			availability = "available"
		}
		name := auth.DisplayName
		if name == "" {
			name = "BBM-" + auth.PIN
		}
		rec = &IdentityRecord{
			PIN:             auth.PIN,
			DisplayName:     name,
			StatusMessage:   auth.StatusMessage,
			Availability:    availability,
			NowPlaying:      auth.NowPlaying,
			AvatarDigest:    auth.AvatarDigest,
			SigningPubKey:   auth.SigningPubKey,
			AgreementPubKey: auth.AgreementPubKey,
			RegisteredAt:    now,
			LastSeen:        now,
		}
		s.state.Identities[auth.PIN] = rec
	}

	if err := s.saveLocked(); err != nil {
		return nil, err
	}
	cp := *rec
	s.fsWrite("wb_identities", cp.PIN, &cp)
	return &cp, nil
}

func (s *Store) UpdateProfile(pin string, p protocol.PresencePayload) (*IdentityRecord, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	rec, ok := s.state.Identities[pin]
	if !ok {
		return nil, fmt.Errorf("unknown PIN: %s", pin)
	}
	if p.DisplayName != "" {
		rec.DisplayName = p.DisplayName
	}
	rec.StatusMessage = p.StatusMessage
	if p.Availability != "" {
		rec.Availability = p.Availability
	}
	rec.NowPlaying = p.NowPlaying
	rec.AvatarDigest = p.AvatarDigest
	rec.LastSeen = time.Now().UnixMilli()
	_ = s.saveLocked()
	cp := *rec
	s.fsWrite("wb_identities", cp.PIN, &cp)
	return &cp, nil
}

func (s *Store) TouchLastSeen(pin string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if rec, ok := s.state.Identities[pin]; ok {
		rec.LastSeen = time.Now().UnixMilli()
		_ = s.saveLocked()
		cp := *rec
		s.fsWrite("wb_identities", cp.PIN, &cp)
	}
}

func (s *Store) GetIdentity(pin string) (*IdentityRecord, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	rec, ok := s.state.Identities[pin]
	if !ok {
		return nil, false
	}
	cp := *rec
	return &cp, true
}

func (s *Store) AddContactLink(a, b string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.state.Contacts[a] == nil {
		s.state.Contacts[a] = make(map[string]bool)
	}
	if s.state.Contacts[b] == nil {
		s.state.Contacts[b] = make(map[string]bool)
	}
	s.state.Contacts[a][b] = true
	s.state.Contacts[b][a] = true
	_ = s.saveLocked()
	s.fsWrite("wb_contacts", a, s.state.Contacts[a])
	s.fsWrite("wb_contacts", b, s.state.Contacts[b])
}

func (s *Store) GetContacts(pin string) []string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	set := s.state.Contacts[pin]
	out := make([]string, 0, len(set))
	for peer := range set {
		out = append(out, peer)
	}
	return out
}

func (s *Store) EnqueueFrame(toPIN string, frame protocol.WireFrame) {
	s.mu.Lock()
	defer s.mu.Unlock()
	q := s.state.Queues[toPIN]
	q = append(q, frame)
	if len(q) > MaxOfflineQueuePerPIN {
		q = q[len(q)-MaxOfflineQueuePerPIN:]
	}
	s.state.Queues[toPIN] = q
	_ = s.saveLocked()
	s.fsWrite("wb_queues", toPIN, q)
}

func (s *Store) DrainQueue(pin string) []protocol.WireFrame {
	s.mu.Lock()
	defer s.mu.Unlock()
	q := s.state.Queues[pin]
	if len(q) == 0 {
		return nil
	}
	out := make([]protocol.WireFrame, len(q))
	copy(out, q)
	delete(s.state.Queues, pin)
	_ = s.saveLocked()
	s.fsDelete("wb_queues", pin)
	return out
}

func (s *Store) UpsertChannel(channelPIN, name, ownerPIN string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	ch, ok := s.state.Channels[channelPIN]
	if !ok {
		ch = &ChannelRecord{
			ChannelPIN:  channelPIN,
			Name:        name,
			OwnerPIN:    ownerPIN,
			Subscribers: map[string]bool{ownerPIN: true},
			CreatedAt:   time.Now().UnixMilli(),
		}
		s.state.Channels[channelPIN] = ch
	} else if name != "" {
		ch.Name = name
	}
	_ = s.saveLocked()
	s.fsWrite("wb_channels", channelPIN, ch)
}

func (s *Store) SetChannelSubscription(channelPIN, subscriberPIN string, subscribe bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	ch, ok := s.state.Channels[channelPIN]
	if !ok {
		return
	}
	if subscribe {
		ch.Subscribers[subscriberPIN] = true
	} else {
		delete(ch.Subscribers, subscriberPIN)
	}
	_ = s.saveLocked()
	s.fsWrite("wb_channels", channelPIN, ch)
}

func (s *Store) GetChannelSubscribers(channelPIN string) []string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	ch, ok := s.state.Channels[channelPIN]
	if !ok {
		return nil
	}
	out := make([]string, 0, len(ch.Subscribers))
	for pin := range ch.Subscribers {
		out = append(out, pin)
	}
	return out
}

func (s *Store) SaveBlob(data []byte) (string, error) {
	if len(data) > MaxBlobSizeBytes {
		return "", ErrBlobTooLarge
	}
	idBytes := make([]byte, 16)
	if _, err := rand.Read(idBytes); err != nil {
		return "", err
	}
	id := hex.EncodeToString(idBytes)

	// Persist small encrypted blobs (voice notes, compact images) in Firestore so they survive Cloud Run restarts.
	if s.fs != nil && len(data) <= maxFirestoreBlobBytes {
		blobDoc := struct {
			DataB64 string `json:"data_b64"`
			Size    int    `json:"size"`
		}{
			DataB64: base64.StdEncoding.EncodeToString(data),
			Size:    len(data),
		}
		if err := s.fs.putJSONDoc("wb_blobs", id, blobDoc); err == nil {
			return id, nil
		}
	}

	path := filepath.Join(s.blobDir, id)
	if err := os.WriteFile(path, data, 0o600); err != nil {
		return "", err
	}
	return id, nil
}

func (s *Store) LoadBlob(id string) ([]byte, error) {
	if len(id) != 32 {
		return nil, ErrBlobNotFound
	}
	if _, err := hex.DecodeString(id); err != nil {
		return nil, ErrBlobNotFound
	}
	if s.fs != nil {
		var blobDoc struct {
			DataB64 string `json:"data_b64"`
		}
		if err := s.fs.getJSONDoc("wb_blobs", id, &blobDoc); err == nil && blobDoc.DataB64 != "" {
			return base64.StdEncoding.DecodeString(blobDoc.DataB64)
		}
	}
	data, err := os.ReadFile(filepath.Join(s.blobDir, id))
	if errors.Is(err, os.ErrNotExist) {
		return nil, ErrBlobNotFound
	}
	return data, err
}

func (s *Store) Stats() (identities int, queued int, channels int) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	identities = len(s.state.Identities)
	channels = len(s.state.Channels)
	for _, q := range s.state.Queues {
		queued += len(q)
	}
	return
}
