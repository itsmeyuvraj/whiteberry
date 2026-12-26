import Foundation
import SwiftUI

// MARK: - Identity & Presence

public enum Availability: String, Codable, CaseIterable, Identifiable, Sendable {
    case available
    case busy
    case away
    case offline

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .available: return "Available"
        case .busy: return "Busy"
        case .away: return "Away"
        case .offline: return "Appear Offline"
        }
    }

    public var color: Color {
        switch self {
        case .available: return Color(red: 0.18, green: 0.80, blue: 0.44)
        case .busy: return Color(red: 0.90, green: 0.22, blue: 0.21)
        case .away: return Color(red: 0.96, green: 0.65, blue: 0.14)
        case .offline: return Color(white: 0.48)
        }
    }
}

public struct UserProfile: Codable, Sendable, Equatable {
    public var displayName: String
    public var statusMessage: String
    public var availability: Availability
    public var nowPlaying: String
    public var shareMusicEnabled: Bool
    public var avatarData: Data?
    public var avatarEmoji: String

    public init(
        displayName: String = "Mac User",
        statusMessage: String = "On WhiteBerry",
        availability: Availability = .available,
        nowPlaying: String = "",
        shareMusicEnabled: Bool = false,
        avatarData: Data? = nil,
        avatarEmoji: String = "🫐"
    ) {
        self.displayName = displayName
        self.statusMessage = statusMessage
        self.availability = availability
        self.nowPlaying = nowPlaying
        self.shareMusicEnabled = shareMusicEnabled
        self.avatarData = avatarData
        self.avatarEmoji = avatarEmoji
    }
}

public struct BBMContact: Identifiable, Codable, Sendable, Equatable {
    public var id: String { pin }
    public let pin: String
    public var displayName: String
    public var nickname: String?
    public var statusMessage: String
    public var category: String
    public var availability: Availability
    public var nowPlaying: String
    public var avatarEmoji: String
    public var avatarData: Data?
    public var signingPubKey: String
    public var agreementPubKey: String
    public var isOnline: Bool
    public var isVerified: Bool
    public var isBlocked: Bool
    public var isMuted: Bool
    public var isLANPeer: Bool
    public var lastSeen: Date

    public var effectiveName: String {
        if let nick = nickname, !nick.isEmpty { return nick }
        return displayName.isEmpty ? "BBM-\(pin)" : displayName
    }

    public init(
        pin: String,
        displayName: String,
        nickname: String? = nil,
        statusMessage: String = "",
        category: String = "Contacts",
        availability: Availability = .offline,
        nowPlaying: String = "",
        avatarEmoji: String = "👤",
        avatarData: Data? = nil,
        signingPubKey: String = "",
        agreementPubKey: String = "",
        isOnline: Bool = false,
        isVerified: Bool = false,
        isBlocked: Bool = false,
        isMuted: Bool = false,
        isLANPeer: Bool = false,
        lastSeen: Date = .now
    ) {
        self.pin = pin.uppercased()
        self.displayName = displayName
        self.nickname = nickname
        self.statusMessage = statusMessage
        self.category = category
        self.availability = availability
        self.nowPlaying = nowPlaying
        self.avatarEmoji = avatarEmoji
        self.avatarData = avatarData
        self.signingPubKey = signingPubKey
        self.agreementPubKey = agreementPubKey
        self.isOnline = isOnline
        self.isVerified = isVerified
        self.isBlocked = isBlocked
        self.isMuted = isMuted
        self.isLANPeer = isLANPeer
        self.lastSeen = lastSeen
    }
}

public struct PendingInvite: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let fromPIN: String
    public var displayName: String
    public var message: String
    public var signingPubKey: String
    public var agreementPubKey: String
    public let receivedAt: Date
    public let isOutgoing: Bool
}

// MARK: - Messaging

public enum MessageDeliveryStatus: String, Codable, Sendable {
    case sending
    case sent
    case delivered
    case read
    case failed
    case retracted
}

public enum MessageKind: String, Codable, Sendable {
    case text
    case ping
    case voiceNote
    case image
    case file
    case contactCard
    case location
    case broadcast
    case system
}

public struct MessageAttachment: Codable, Sendable, Equatable {
    public let blobID: String?
    public let encryptionKeyB64: String?
    public let fileName: String
    public let mimeType: String
    public let sizeBytes: Int
    public let durationSeconds: Double?
    public let localPath: String?
    public let sha256Hex: String?
    public let isHD: Bool

    public init(
        blobID: String? = nil,
        encryptionKeyB64: String? = nil,
        fileName: String,
        mimeType: String,
        sizeBytes: Int,
        durationSeconds: Double? = nil,
        localPath: String? = nil,
        sha256Hex: String? = nil,
        isHD: Bool = false
    ) {
        self.blobID = blobID
        self.encryptionKeyB64 = encryptionKeyB64
        self.fileName = fileName
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.durationSeconds = durationSeconds
        self.localPath = localPath
        self.sha256Hex = sha256Hex
        self.isHD = isHD
    }
}

public struct BBMMessage: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let threadID: String // peer PIN or "group:<uuid>"
    public let senderPIN: String
    public let isOutgoing: Bool
    public var kind: MessageKind
    public var text: String
    public var timestamp: Date
    public var status: MessageDeliveryStatus
    public var replyToID: String?
    public var replyToPreview: String?
    public var timerSeconds: Int? // Disappearing / timed BBM message duration
    public var isRevealed: Bool
    public var revealStartedAt: Date?
    public var isExpired: Bool
    public var isEdited: Bool
    public var reactions: [String: [String]] // emoji -> [PIN]
    public var attachment: MessageAttachment?
    public var sharedPINCard: String?
    public var locationLabel: String?
    public var latitude: Double?
    public var longitude: Double?
    public var viaLAN: Bool
    public var readByPINs: [String] // For group D/R read tracking

    public init(
        id: String = UUID().uuidString,
        threadID: String,
        senderPIN: String,
        isOutgoing: Bool,
        kind: MessageKind = .text,
        text: String,
        timestamp: Date = .now,
        status: MessageDeliveryStatus = .sending,
        replyToID: String? = nil,
        replyToPreview: String? = nil,
        timerSeconds: Int? = nil,
        isRevealed: Bool = false,
        revealStartedAt: Date? = nil,
        isExpired: Bool = false,
        isEdited: Bool = false,
        reactions: [String: [String]] = [:],
        attachment: MessageAttachment? = nil,
        sharedPINCard: String? = nil,
        locationLabel: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        viaLAN: Bool = false,
        readByPINs: [String] = []
    ) {
        self.id = id
        self.threadID = threadID
        self.senderPIN = senderPIN
        self.isOutgoing = isOutgoing
        self.kind = kind
        self.text = text
        self.timestamp = timestamp
        self.status = status
        self.replyToID = replyToID
        self.replyToPreview = replyToPreview
        self.timerSeconds = timerSeconds
        self.isRevealed = isRevealed
        self.revealStartedAt = revealStartedAt
        self.isExpired = isExpired
        self.isEdited = isEdited
        self.reactions = reactions
        self.attachment = attachment
        self.sharedPINCard = sharedPINCard
        self.locationLabel = locationLabel
        self.latitude = latitude
        self.longitude = longitude
        self.viaLAN = viaLAN
        self.readByPINs = readByPINs
    }
}

public struct ChatThread: Identifiable, Codable, Sendable, Equatable {
    public let id: String // peer PIN or "group:<groupID>"
    public let isGroup: Bool
    public var title: String
    public var unreadCount: Int
    public var lastMessagePreview: String
    public var lastMessageStatus: MessageDeliveryStatus?
    public var lastMessageOutgoing: Bool
    public var lastActivity: Date
    public var isPinned: Bool
    public var isMuted: Bool
    public var draftText: String
    public var peerIsTyping: Bool
}

// MARK: - BBM Groups

public struct BBMGroup: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var description: String
    public var iconEmoji: String
    public var adminPINs: [String]
    public var memberPINs: [String]
    public var pictures: [GroupPicture]
    public var lists: [GroupChecklist]
    public var events: [GroupEvent]
    public let createdAt: Date

    public var threadID: String { "group:\(id)" }
}

public struct GroupPicture: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let uploaderPIN: String
    public var caption: String
    public var localPath: String?
    public var placeholderColorHex: String
    public var likes: [String]
    public let uploadedAt: Date
}

public struct GroupChecklist: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var title: String
    public var items: [GroupChecklistItem]
}

public struct GroupChecklistItem: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var title: String
    public var isCompleted: Bool
    public var assigneePIN: String?
}

public struct GroupEvent: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var title: String
    public var location: String
    public var startsAt: Date
    public var rsvpYes: [String]
    public var rsvpNo: [String]
}

// MARK: - BBM Channels

public struct BBMChannel: Identifiable, Codable, Sendable, Equatable {
    public var id: String { channelPIN }
    public let channelPIN: String
    public var name: String
    public var description: String
    public var ownerPIN: String
    public var category: String
    public var iconEmoji: String
    public var subscriberCount: Int
    public var isSubscribed: Bool
    public var isOwner: Bool
    public var posts: [ChannelPost]
}

public struct ChannelPost: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let channelPIN: String
    public var text: String
    public var likes: [String]
    public var comments: [ChannelComment]
    public let postedAt: Date
}

public struct ChannelComment: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let authorPIN: String
    public var authorName: String
    public var text: String
    public let postedAt: Date
}

// MARK: - Recent Updates (BBM Feeds)

public enum FeedEventKind: String, Codable, Sendable {
    case statusChange
    case avatarChange
    case nowPlaying
    case contactAdded
    case channelPost
}

public struct BBMFeedItem: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let actorPIN: String
    public var actorName: String
    public var actorEmoji: String
    public var kind: FeedEventKind
    public var content: String
    public var likes: [String]
    public let timestamp: Date
}

// MARK: - Transport State

public enum ConnectionState: String, Sendable {
    case disconnected
    case connecting
    case connected

    public var label: String {
        switch self {
        case .disconnected: return "Offline"
        case .connecting: return "Connecting..."
        case .connected: return "Connected"
        }
    }
}

public struct AppSettings: Codable, Sendable {
    public var relayURL: String
    public var relayEnabled: Bool
    public var lanDiscoveryEnabled: Bool
    public var soundEffectsEnabled: Bool
    public var showReadReceipts: Bool
    public var showTypingIndicators: Bool
    public var autoDownloadMedia: Bool
    public var defaultMessageTimer: Int // 0 = off
    public var launchNotifications: Bool
    public var allowKeyRotationFlag: Bool

    public static let `default` = AppSettings(
        relayURL: "wss://whiteberry-relay-ioeoaguvfq-as.a.run.app/ws",
        relayEnabled: true,
        lanDiscoveryEnabled: true,
        soundEffectsEnabled: true,
        showReadReceipts: true,
        showTypingIndicators: true,
        autoDownloadMedia: true,
        defaultMessageTimer: 0,
        launchNotifications: true,
        allowKeyRotationFlag: false
    )
}
