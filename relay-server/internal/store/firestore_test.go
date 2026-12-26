package store

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"whiteberry/relay/internal/protocol"
)

func TestFirestoreHydrationAndWriteThrough(t *testing.T) {
	var mu sync.Mutex
	docs := make(map[string]map[string]fsDoc)

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if got := r.Header.Get("Authorization"); got != "Bearer test-token" {
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		// Path format: /v1/projects/{p}/databases/{db}/documents/{col}[/{docID}]
		idx := strings.Index(r.URL.Path, "/documents/")
		if idx < 0 {
			http.Error(w, "bad path", http.StatusBadRequest)
			return
		}
		parts := strings.Split(strings.TrimPrefix(r.URL.Path[idx+len("/documents/"):], "/"), "/")
		col := parts[0]

		mu.Lock()
		defer mu.Unlock()
		if docs[col] == nil {
			docs[col] = make(map[string]fsDoc)
		}

		if len(parts) == 1 && r.Method == http.MethodGet {
			list := make([]fsDoc, 0, len(docs[col]))
			for _, d := range docs[col] {
				list = append(list, d)
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"documents": list})
			return
		}
		if len(parts) == 2 {
			docID := parts[1]
			switch r.Method {
			case http.MethodPatch:
				var doc fsDoc
				_ = json.NewDecoder(r.Body).Decode(&doc)
				doc.Name = "projects/p/databases/d/documents/" + col + "/" + docID
				docs[col][docID] = doc
				_ = json.NewEncoder(w).Encode(doc)
			case http.MethodGet:
				doc, ok := docs[col][docID]
				if !ok {
					http.Error(w, "not found", http.StatusNotFound)
					return
				}
				_ = json.NewEncoder(w).Encode(doc)
			case http.MethodDelete:
				delete(docs[col], docID)
				w.WriteHeader(http.StatusOK)
			}
			return
		}
		http.Error(w, "unsupported", http.StatusBadRequest)
	}))
	defer srv.Close()

	cfg := &FirestoreConfig{
		ProjectID:   "test-proj",
		DatabaseID:  "whiteberry-db",
		APIBase:     srv.URL,
		StaticToken: "test-token",
	}

	// Instance 1 writes identity, offline queue, channel, and encrypted blob.
	s1, err := NewWithFirestore(t.TempDir(), false, cfg)
	if err != nil {
		t.Fatalf("new s1: %v", err)
	}
	if s1.BackendName() != "firestore" {
		t.Fatalf("expected firestore backend, got %s", s1.BackendName())
	}
	if _, err := s1.RegisterOrVerify(protocol.AuthResponsePayload{
		PIN:           "7DEABFC4",
		DisplayName:   "Alice",
		SigningPubKey: "sigKey1",
	}); err != nil {
		t.Fatalf("register: %v", err)
	}
	s1.EnqueueFrame("7DEABFC4", protocol.WireFrame{ID: "m1", Type: protocol.TypeMessage, To: "7DEABFC4"})
	s1.UpsertChannel("C00AAAAA", "News", "7DEABFC4")
	blobID, err := s1.SaveBlob([]byte("encrypted-voice-note"))
	if err != nil {
		t.Fatalf("save blob: %v", err)
	}

	// Instance 2 simulates a Cloud Run cold start against a fresh empty temp dir.
	s2, err := NewWithFirestore(t.TempDir(), false, cfg)
	if err != nil {
		t.Fatalf("new s2: %v", err)
	}
	rec, ok := s2.GetIdentity("7DEABFC4")
	if !ok || rec.DisplayName != "Alice" || rec.SigningPubKey != "sigKey1" {
		t.Fatalf("identity did not hydrate from firestore: %+v ok=%v", rec, ok)
	}
	if q := s2.DrainQueue("7DEABFC4"); len(q) != 1 || q[0].ID != "m1" {
		t.Fatalf("queue did not hydrate from firestore: %+v", q)
	}
	if subs := s2.GetChannelSubscribers("C00AAAAA"); len(subs) != 1 || subs[0] != "7DEABFC4" {
		t.Fatalf("channel did not hydrate from firestore: %+v", subs)
	}
	blobData, err := s2.LoadBlob(blobID)
	if err != nil || string(blobData) != "encrypted-voice-note" {
		t.Fatalf("blob did not persist in firestore: %v %q", err, string(blobData))
	}

	// Instance 3 verifies drained queue stayed deleted in Firestore.
	s3, err := NewWithFirestore(t.TempDir(), false, cfg)
	if err != nil {
		t.Fatalf("new s3: %v", err)
	}
	if q := s3.DrainQueue("7DEABFC4"); len(q) != 0 {
		t.Fatalf("expected empty drained queue after restart, got %d", len(q))
	}
}
