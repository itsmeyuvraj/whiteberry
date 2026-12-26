import Foundation

/// Wire protocol frames matching `relay-server/internal/protocol/messages.go` exactly.
public enum WireFrameType: String, Codable, Sendable {
    case authChallenge = "auth_challenge"
    case authResponse = "auth_response"
    case authOK = "auth_ok"
    case authError = "auth_error"
    case pingPong = "ping_pong"
    case message = "message"
    case receipt = "receipt"
    case typing = "typing"
    case presence = "presence"
    case contactInvite = "contact_invite"
    case contactResponse = "contact_response"
    case retract = "retract"
    case edit = "edit"
    case profileUpdate = "profile_update"
    case groupSync = "group_sync"
    case channelPost = "channel_post"
    case channelComment = "channel_comment"
    case channelSubscribe = "channel_subscribe"
    case feedEvent = "feed_event"
    case lookupPIN = "lookup_pin"
    case lookupResult = "lookup_result"
    case error = "error"
}

public struct WireFrame: Codable, Sendable {
    public let version: Int
    public let id: String
    public let type: WireFrameType
    public let from: String?
    public let to: String?
    public let timestamp: Int64
    public let payload: Data?

    public init(
        version: Int = 1,
        id: String = UUID().uuidString,
        type: WireFrameType,
        from: String? = nil,
        to: String? = nil,
        timestamp: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        payload: Data? = nil
    ) {
        self.version = version
        self.id = id
        self.type = type
        self.from = from
        self.to = to
        self.timestamp = timestamp
        self.payload = payload
    }

    enum CodingKeys: String, CodingKey {
        case version, id, type, from, to, timestamp, payload
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(WireFrameType.self, forKey: .type)
        from = try c.decodeIfPresent(String.self, forKey: .from)
        to = try c.decodeIfPresent(String.self, forKey: .to)
        timestamp = try c.decode(Int64.self, forKey: .timestamp)
        if let raw = try c.decodeIfPresent(AnyCodableJSON.self, forKey: .payload) {
            payload = try JSONEncoder().encode(raw)
        } else {
            payload = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(id, forKey: .id)
        try c.encode(type, forKey: .type)
        try c.encodeIfPresent(from, forKey: .from)
        try c.encodeIfPresent(to, forKey: .to)
        try c.encode(timestamp, forKey: .timestamp)
        if let payload, let anyVal = try? JSONDecoder().decode(AnyCodableJSON.self, from: payload) {
            try c.encode(anyVal, forKey: .payload)
        }
    }

    public func decodePayload<T: Decodable>(_ type: T.Type) -> T? {
        guard let payload else { return nil }
        return try? JSONDecoder().decode(type, from: payload)
    }

    public static func encodePayload<T: Encodable>(_ value: T) -> Data? {
        try? JSONEncoder().encode(value)
    }
}

public struct AuthChallengePayload: Codable, Sendable {
    public let nonce: String
    public let serverTime: Int64

    enum CodingKeys: String, CodingKey {
        case nonce
        case serverTime = "server_time"
    }
}

public struct AuthResponsePayload: Codable, Sendable {
    public let pin: String
    public let displayName: String
    public let statusMessage: String
    public let availability: String
    public let nowPlaying: String?
    public let avatarDigest: String?
    public let signingPubKey: String
    public let agreementPubKey: String
    public let nonce: String
    public let signature: String
    public let timestamp: Int64
    public let keyRotation: Bool?

    enum CodingKeys: String, CodingKey {
        case pin
        case displayName = "display_name"
        case statusMessage = "status_message"
        case availability
        case nowPlaying = "now_playing"
        case avatarDigest = "avatar_digest"
        case signingPubKey = "signing_pub_key"
        case agreementPubKey = "agreement_pub_key"
        case nonce, signature, timestamp
        case keyRotation = "key_rotation"
    }
}

public struct AuthOKPayload: Codable, Sendable {
    public let pin: String
    public let queuedCount: Int
    public let onlineContacts: [PresencePayload]?
    public let serverTime: Int64

    enum CodingKeys: String, CodingKey {
        case pin
        case queuedCount = "queued_count"
        case onlineContacts = "online_contacts"
        case serverTime = "server_time"
    }
}

public struct WireErrorPayload: Codable, Sendable {
    public let code: String
    public let message: String
}

public struct PresencePayload: Codable, Sendable {
    public let pin: String
    public let displayName: String
    public let statusMessage: String
    public let availability: String
    public let nowPlaying: String?
    public let avatarDigest: String?
    public let signingPubKey: String?
    public let agreementPubKey: String?
    public let online: Bool
    public let lastSeen: Int64

    enum CodingKeys: String, CodingKey {
        case pin
        case displayName = "display_name"
        case statusMessage = "status_message"
        case availability
        case nowPlaying = "now_playing"
        case avatarDigest = "avatar_digest"
        case signingPubKey = "signing_pub_key"
        case agreementPubKey = "agreement_pub_key"
        case online
        case lastSeen = "last_seen"
    }
}

public struct ReceiptPayload: Codable, Sendable {
    public let messageID: String
    public let status: String
    public let groupID: String?

    enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case status
        case groupID = "group_id"
    }
}

public struct TypingPayload: Codable, Sendable {
    public let isTyping: Bool
    public let threadID: String?

    enum CodingKeys: String, CodingKey {
        case isTyping = "is_typing"
        case threadID = "thread_id"
    }
}

public struct InvitePayload: Codable, Sendable {
    public let displayName: String
    public let message: String
    public let signingPubKey: String
    public let agreementPubKey: String

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
        case message
        case signingPubKey = "signing_pub_key"
        case agreementPubKey = "agreement_pub_key"
    }
}

public struct InviteResponsePayload: Codable, Sendable {
    public let accepted: Bool
    public let displayName: String
    public let signingPubKey: String
    public let agreementPubKey: String

    enum CodingKeys: String, CodingKey {
        case accepted
        case displayName = "display_name"
        case signingPubKey = "signing_pub_key"
        case agreementPubKey = "agreement_pub_key"
    }
}

public struct DecryptedMessageBody: Codable, Sendable {
    public let kind: MessageKind
    public let text: String
    public let timerSeconds: Int?
    public let replyToID: String?
    public let replyToPreview: String?
    public let attachment: MessageAttachment?
    public let sharedPINCard: String?
    public let locationLabel: String?
    public let latitude: Double?
    public let longitude: Double?
}

public struct EncryptedMessageWirePayload: Codable, Sendable {
    public let envelope: EncryptedEnvelope?
    public let plaintextFallback: DecryptedMessageBody?
    public let senderSigningPubKey: String?
    public let senderAgreementPubKey: String?

    enum CodingKeys: String, CodingKey {
        case envelope
        case plaintextFallback = "plaintext_fallback"
        case senderSigningPubKey = "sender_signing_pub_key"
        case senderAgreementPubKey = "sender_agreement_pub_key"
    }
}

public struct RetractPayload: Codable, Sendable {
    public let messageID: String
    enum CodingKeys: String, CodingKey { case messageID = "message_id" }
}

public struct EditPayload: Codable, Sendable {
    public let messageID: String
    public let newText: String
    enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case newText = "new_text"
    }
}

public struct GroupSyncPayload: Codable, Sendable {
    public let groupID: String
    public let action: String
    public let memberPINs: [String]
    public let plaintextJSON: String?

    enum CodingKeys: String, CodingKey {
        case groupID = "group_id"
        case action
        case memberPINs = "member_pins"
        case plaintextJSON = "plaintext_json"
    }
}

public struct ChannelPostPayload: Codable, Sendable {
    public let channelPIN: String
    public let channelName: String?
    public let action: String
    public let postID: String?
    public let text: String?
    public let mediaBlobID: String?

    enum CodingKeys: String, CodingKey {
        case channelPIN = "channel_pin"
        case channelName = "channel_name"
        case action
        case postID = "post_id"
        case text
        case mediaBlobID = "media_blob_id"
    }
}

public struct ChannelSubscribePayload: Codable, Sendable {
    public let channelPIN: String
    public let subscribe: Bool
    enum CodingKeys: String, CodingKey {
        case channelPIN = "channel_pin"
        case subscribe
    }
}

public struct ChannelCommentPayload: Codable, Sendable {
    public let channelPIN: String
    public let postID: String
    public let commentID: String
    public let text: String
    enum CodingKeys: String, CodingKey {
        case channelPIN = "channel_pin"
        case postID = "post_id"
        case commentID = "comment_id"
        case text
    }
}

public struct LookupPINPayload: Codable, Sendable {
    public let pin: String
}

public struct LookupResultPayload: Codable, Sendable {
    public let found: Bool
    public let pin: String
    public let profile: PresencePayload?
}

public struct FeedEventPayload: Codable, Sendable {
    public let kind: FeedEventKind
    public let actorName: String
    public let actorEmoji: String
    public let content: String
    enum CodingKeys: String, CodingKey {
        case kind
        case actorName = "actor_name"
        case actorEmoji = "actor_emoji"
        case content
    }
}

/// Recursive JSON wrapper enabling raw nested `payload` objects compatible with Go's `json.RawMessage`.
public enum AnyCodableJSON: Codable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([AnyCodableJSON])
    case object([String: AnyCodableJSON])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([AnyCodableJSON].self) {
            self = .array(a)
        } else if let o = try? container.decode([String: AnyCodableJSON].self) {
            self = .object(o)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let b): try container.encode(b)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .string(let s): try container.encode(s)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        }
    }
}
