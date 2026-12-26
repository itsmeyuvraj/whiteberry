package protocol

import "encoding/json"

const ProtocolVersion = 1

// Frame types matching macos/Sources/BBMSilicon/Models/WireProtocol.swift exactly.
const (
	TypeAuthChallenge    = "auth_challenge"
	TypeAuthResponse     = "auth_response"
	TypeAuthOK           = "auth_ok"
	TypeAuthError        = "auth_error"
	TypePingPong         = "ping_pong"
	TypeMessage          = "message"
	TypeReceipt          = "receipt"
	TypeTyping           = "typing"
	TypePresence         = "presence"
	TypeContactInvite    = "contact_invite"
	TypeContactResponse  = "contact_response"
	TypeRetract          = "retract"
	TypeEdit             = "edit"
	TypeProfileUpdate    = "profile_update"
	TypeGroupSync        = "group_sync"
	TypeChannelPost      = "channel_post"
	TypeChannelComment   = "channel_comment"
	TypeChannelSubscribe = "channel_subscribe"
	TypeFeedEvent        = "feed_event"
	TypeLookupPIN        = "lookup_pin"
	TypeLookupResult     = "lookup_result"
	TypeError            = "error"
)

// WireFrame is the universal JSON envelope for WebSocket and LAN TCP frames.
type WireFrame struct {
	Version   int             `json:"version"`
	ID        string          `json:"id"`
	Type      string          `json:"type"`
	From      string          `json:"from,omitempty"`
	To        string          `json:"to,omitempty"`
	Timestamp int64           `json:"timestamp"`
	Payload   json.RawMessage `json:"payload,omitempty"`
}

type AuthChallengePayload struct {
	Nonce      string `json:"nonce"`
	ServerTime int64  `json:"server_time"`
}

type AuthResponsePayload struct {
	PIN             string `json:"pin"`
	DisplayName     string `json:"display_name"`
	StatusMessage   string `json:"status_message"`
	Availability    string `json:"availability"`
	NowPlaying      string `json:"now_playing,omitempty"`
	AvatarDigest    string `json:"avatar_digest,omitempty"`
	SigningPubKey   string `json:"signing_pub_key"`
	AgreementPubKey string `json:"agreement_pub_key"`
	Nonce           string `json:"nonce"`
	Signature       string `json:"signature"`
	Timestamp       int64  `json:"timestamp"`
	KeyRotation     bool   `json:"key_rotation,omitempty"`
}

type AuthOKPayload struct {
	PIN            string            `json:"pin"`
	QueuedCount    int               `json:"queued_count"`
	OnlineContacts []PresencePayload `json:"online_contacts,omitempty"`
	ServerTime     int64             `json:"server_time"`
}

type ErrorPayload struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

type PresencePayload struct {
	PIN             string `json:"pin"`
	DisplayName     string `json:"display_name"`
	StatusMessage   string `json:"status_message"`
	Availability    string `json:"availability"`
	NowPlaying      string `json:"now_playing,omitempty"`
	AvatarDigest    string `json:"avatar_digest,omitempty"`
	SigningPubKey   string `json:"signing_pub_key,omitempty"`
	AgreementPubKey string `json:"agreement_pub_key,omitempty"`
	Online          bool   `json:"online"`
	LastSeen        int64  `json:"last_seen"`
}

type ReceiptPayload struct {
	MessageID string `json:"message_id"`
	Status    string `json:"status"` // sent | delivered | read
	GroupID   string `json:"group_id,omitempty"`
}

type LookupPINPayload struct {
	PIN string `json:"pin"`
}

type LookupResultPayload struct {
	Found   bool             `json:"found"`
	PIN     string           `json:"pin"`
	Profile *PresencePayload `json:"profile,omitempty"`
}

type GroupSyncPayload struct {
	GroupID     string   `json:"group_id"`
	Action      string   `json:"action"` // create | invite | message | picture | list | calendar | leave | remove
	MemberPINs  []string `json:"member_pins,omitempty"`
	EncryptedData string `json:"encrypted_data,omitempty"`
	PlaintextJSON string `json:"plaintext_json,omitempty"`
}

type ChannelPostPayload struct {
	ChannelPIN string `json:"channel_pin"`
	ChannelName string `json:"channel_name,omitempty"`
	Action     string `json:"action"` // create | post | like | delete
	PostID     string `json:"post_id,omitempty"`
	Text       string `json:"text,omitempty"`
	MediaBlobID string `json:"media_blob_id,omitempty"`
}

type ChannelSubscribePayload struct {
	ChannelPIN string `json:"channel_pin"`
	Subscribe  bool   `json:"subscribe"`
}

type ChannelCommentPayload struct {
	ChannelPIN string `json:"channel_pin"`
	PostID     string `json:"post_id"`
	CommentID  string `json:"comment_id"`
	Text       string `json:"text"`
}

func MustMarshalPayload(v any) json.RawMessage {
	b, _ := json.Marshal(v)
	return b
}
