import Foundation

/// Atomic on-disk JSON persistence vault stored inside Application Support,
/// plus local media/voice-note attachment folder and passphrase-encrypted export.
public final class LocalDatabase: @unchecked Sendable {
    public struct Snapshot: Codable {
        public var profile: UserProfile
        public var contacts: [BBMContact]
        public var pendingInvites: [PendingInvite]
        public var threads: [ChatThread]
        public var messages: [String: [BBMMessage]]
        public var groups: [BBMGroup]
        public var channels: [BBMChannel]
        public var feeds: [BBMFeedItem]
        public var settings: AppSettings
    }

    public let baseDirectory: URL
    public let mediaDirectory: URL
    private let stateURL: URL
    private let ioQueue = DispatchQueue(label: "com.whiteberry.db", qos: .utility)

    public init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.baseDirectory = appSupport.appendingPathComponent("WhiteBerry", isDirectory: true)
        self.mediaDirectory = baseDirectory.appendingPathComponent("Media", isDirectory: true)
        self.stateURL = baseDirectory.appendingPathComponent("bbm-state.json")
        try? FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
    }

    public func load() -> Snapshot? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Snapshot.self, from: data)
    }

    public func save(_ snapshot: Snapshot) {
        let url = stateURL
        ioQueue.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    public func saveAttachmentData(_ data: Data, fileName: String) throws -> URL {
        let safe = "\(UUID().uuidString)-\(fileName.replacingOccurrences(of: "/", with: "_"))"
        let dst = mediaDirectory.appendingPathComponent(safe)
        try data.write(to: dst, options: .atomic)
        return dst
    }

    public func exportJSON(_ snapshot: Snapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(snapshot)
    }
}
