import Foundation

/// Orchestrates dual transport delivery: prefers direct Bonjour LAN P2P when reachable,
/// falls back to the WebSocket Relay server automatically, queues frames offline,
/// and deduplicates incoming frames by UUID.
@MainActor
public final class TransportManager {
    public let lan: LANTransport
    public let relay: RelayClient

    public var onFrame: ((WireFrame, Bool) -> Void)? // (frame, viaLAN)
    public var onRelayState: ((ConnectionState, String?) -> Void)?
    public var onLANPeers: (([String: String]) -> Void)?
    public var onAuthOK: ((AuthOKPayload) -> Void)?

    private var seenIDs: Set<String> = []
    private var seenOrder: [String] = []
    private var offlineOutbox: [WireFrame] = []
    private let maxSeen = 2000

    public init(identity: HardwareIdentity, crypto: CryptoEngine, profileProvider: @escaping () -> UserProfile) {
        self.lan = LANTransport(identity: identity, crypto: crypto, displayNameProvider: { profileProvider().displayName })
        self.relay = RelayClient(identity: identity, crypto: crypto, profileProvider: profileProvider)

        lan.onFrameReceived = { [weak self] frame, viaLAN in
            self?.handleIncoming(frame, viaLAN: viaLAN)
        }
        lan.onPeersChanged = { [weak self] peers in
            self?.onLANPeers?(peers)
        }
        relay.onFrameReceived = { [weak self] frame in
            self?.handleIncoming(frame, viaLAN: false)
        }
        relay.onConnectionStateChanged = { [weak self] state, msg in
            self?.onRelayState?(state, msg)
            if state == .connected {
                self?.flushOutbox()
            }
        }
        relay.onAuthSucceeded = { [weak self] ok in
            self?.onAuthOK?(ok)
        }
    }

    public func configure(settings: AppSettings) {
        if settings.lanDiscoveryEnabled {
            lan.start()
        } else {
            lan.stop()
        }
        if settings.relayEnabled {
            relay.connect(urlString: settings.relayURL, allowKeyRotation: settings.allowKeyRotationFlag)
        } else {
            relay.disconnect()
        }
    }

    public func shutdown() {
        lan.stop()
        relay.disconnect()
    }

    /// Routes frame via LAN when peer is connected locally; otherwise Relay; otherwise queues offline.
    @discardableResult
    public func send(_ frame: WireFrame, queueIfOffline: Bool = true) -> Bool {
        if let to = frame.to, lan.send(frame, to: to) {
            return true
        }
        if relay.send(frame) {
            return true
        }
        if queueIfOffline {
            offlineOutbox.append(frame)
        }
        return false
    }

    public func sendBroadcast(_ frame: WireFrame) {
        _ = relay.send(frame)
    }

    public var pendingOutboxCount: Int { offlineOutbox.count }

    private func flushOutbox() {
        guard !offlineOutbox.isEmpty else { return }
        let items = offlineOutbox
        offlineOutbox.removeAll()
        for f in items {
            if !relay.send(f) {
                offlineOutbox.append(f)
            }
        }
    }

    private func handleIncoming(_ frame: WireFrame, viaLAN: Bool) {
        // Presence & typing updates should not be dropped solely by reused IDs.
        if frame.type != .typing && frame.type != .presence {
            guard !seenIDs.contains(frame.id) else { return }
            seenIDs.insert(frame.id)
            seenOrder.append(frame.id)
            if seenOrder.count > maxSeen {
                let oldest = seenOrder.removeFirst()
                seenIDs.remove(oldest)
            }
        }
        onFrame?(frame, viaLAN)
    }
}
