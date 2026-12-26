package store

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"
)

const (
	defaultMetadataTokenURL = "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token"
	firestoreAPIBase        = "https://firestore.googleapis.com/v1"
	maxFirestoreBlobBytes   = 650 * 1024 // Stay safely below Firestore's 1 MiB document limit after base64 expansion.
)

var errDocNotFound = errors.New("firestore document not found")

// FirestoreConfig configures the zero-dependency Firestore REST v1 persistence backend.
type FirestoreConfig struct {
	ProjectID   string
	DatabaseID  string
	APIBase     string // Optional override for testing.
	StaticToken string // Optional override for local/testing (FIRESTORE_ACCESS_TOKEN).
}

type firestoreClient struct {
	projectID   string
	databaseID  string
	apiBase     string
	staticToken string
	httpClient  *http.Client

	tokenMu     sync.Mutex
	cachedToken string
	tokenExpiry time.Time
}

func newFirestoreClient(cfg FirestoreConfig) (*firestoreClient, error) {
	if strings.TrimSpace(cfg.ProjectID) == "" || strings.TrimSpace(cfg.DatabaseID) == "" {
		return nil, fmt.Errorf("firestore projectID and databaseID are required")
	}
	base := strings.TrimRight(cfg.APIBase, "/")
	if base == "" {
		base = firestoreAPIBase
	}
	static := cfg.StaticToken
	if static == "" {
		static = os.Getenv("FIRESTORE_ACCESS_TOKEN")
	}
	return &firestoreClient{
		projectID:   cfg.ProjectID,
		databaseID:  cfg.DatabaseID,
		apiBase:     base,
		staticToken: static,
		httpClient:  &http.Client{Timeout: 10 * time.Second},
	}, nil
}

func (fc *firestoreClient) docsBaseURL() string {
	return fmt.Sprintf("%s/projects/%s/databases/%s/documents", fc.apiBase, fc.projectID, fc.databaseID)
}

func (fc *firestoreClient) accessToken(ctx context.Context) (string, error) {
	if fc.staticToken != "" {
		return fc.staticToken, nil
	}
	fc.tokenMu.Lock()
	defer fc.tokenMu.Unlock()
	if fc.cachedToken != "" && time.Now().Before(fc.tokenExpiry) {
		return fc.cachedToken, nil
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, defaultMetadataTokenURL, nil)
	if err != nil {
		return "", err
	}
	req.Header.Set("Metadata-Flavor", "Google")
	resp, err := fc.httpClient.Do(req)
	if err != nil {
		return "", fmt.Errorf("metadata token request failed: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return "", fmt.Errorf("metadata token status %d: %s", resp.StatusCode, string(body))
	}
	var tok struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int    `json:"expires_in"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&tok); err != nil {
		return "", err
	}
	if tok.AccessToken == "" {
		return "", errors.New("empty access token from metadata server")
	}
	ttl := time.Duration(tok.ExpiresIn-60) * time.Second
	if ttl < 30*time.Second {
		ttl = 30 * time.Second
	}
	fc.cachedToken = tok.AccessToken
	fc.tokenExpiry = time.Now().Add(ttl)
	return fc.cachedToken, nil
}

type fsDoc struct {
	Name   string                     `json:"name,omitempty"`
	Fields map[string]fsValue         `json:"fields"`
}

type fsValue struct {
	StringValue *string `json:"stringValue,omitempty"`
}

func fsString(s string) fsValue {
	return fsValue{StringValue: &s}
}

func (fc *firestoreClient) putJSONDoc(collection, docID string, v any) error {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	payload, err := json.Marshal(v)
	if err != nil {
		return err
	}
	doc := fsDoc{
		Fields: map[string]fsValue{
			"json":       fsString(string(payload)),
			"updated_at": fsString(time.Now().UTC().Format(time.RFC3339Nano)),
		},
	}
	body, err := json.Marshal(doc)
	if err != nil {
		return err
	}
	endpoint := fmt.Sprintf("%s/%s/%s", fc.docsBaseURL(), url.PathEscape(collection), url.PathEscape(docID))
	return fc.doAuthJSON(ctx, http.MethodPatch, endpoint, body, nil)
}

func (fc *firestoreClient) getJSONDoc(collection, docID string, out any) error {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	endpoint := fmt.Sprintf("%s/%s/%s", fc.docsBaseURL(), url.PathEscape(collection), url.PathEscape(docID))
	var doc fsDoc
	if err := fc.doAuthJSON(ctx, http.MethodGet, endpoint, nil, &doc); err != nil {
		return err
	}
	rawVal, ok := doc.Fields["json"]
	if !ok || rawVal.StringValue == nil {
		return errDocNotFound
	}
	return json.Unmarshal([]byte(*rawVal.StringValue), out)
}

func (fc *firestoreClient) deleteDoc(collection, docID string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	endpoint := fmt.Sprintf("%s/%s/%s", fc.docsBaseURL(), url.PathEscape(collection), url.PathEscape(docID))
	err := fc.doAuthJSON(ctx, http.MethodDelete, endpoint, nil, nil)
	if errors.Is(err, errDocNotFound) {
		return nil
	}
	return err
}

// listJSONDocs returns docID -> raw JSON string across all pages in a collection.
func (fc *firestoreClient) listJSONDocs(collection string) (map[string]string, error) {
	result := make(map[string]string)
	pageToken := ""
	for {
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		u := fmt.Sprintf("%s/%s?pageSize=200", fc.docsBaseURL(), url.PathEscape(collection))
		if pageToken != "" {
			u += "&pageToken=" + url.QueryEscape(pageToken)
		}
		var page struct {
			Documents     []fsDoc `json:"documents"`
			NextPageToken string  `json:"nextPageToken"`
		}
		err := fc.doAuthJSON(ctx, http.MethodGet, u, nil, &page)
		cancel()
		if errors.Is(err, errDocNotFound) {
			return result, nil
		}
		if err != nil {
			return nil, err
		}
		for _, doc := range page.Documents {
			parts := strings.Split(doc.Name, "/")
			docID := parts[len(parts)-1]
			if f, ok := doc.Fields["json"]; ok && f.StringValue != nil {
				result[docID] = *f.StringValue
			}
		}
		if page.NextPageToken == "" {
			break
		}
		pageToken = page.NextPageToken
	}
	return result, nil
}

func (fc *firestoreClient) doAuthJSON(ctx context.Context, method, endpoint string, body []byte, out any) error {
	token, err := fc.accessToken(ctx)
	if err != nil {
		return err
	}
	var reader io.Reader
	if body != nil {
		reader = bytes.NewReader(body)
	}
	req, err := http.NewRequestWithContext(ctx, method, endpoint, reader)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+token)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := fc.httpClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		return errDocNotFound
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		msg, _ := io.ReadAll(io.LimitReader(resp.Body, 1024))
		return fmt.Errorf("firestore %s %s failed (%d): %s", method, endpoint, resp.StatusCode, string(msg))
	}
	if out != nil {
		return json.NewDecoder(resp.Body).Decode(out)
	}
	return nil
}
