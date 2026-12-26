import Foundation
import Network

/// Peer-to-peer local network transport powered by Apple `Network.framework` Bonjour (`_whiteberry._tcp`).
/// Enables instant, serverless messaging between Apple Silicon Macs on the same LAN/Wi-Fi.
@MainActor
public final class LANTransport {
    public static let serviceType = "_whiteberry._tcp"

    public var onFrameReceived: ((WireFrame, Bool) -> Void)?
    public var onPeersChanged: (([String: String]) -> Void)? // [PIN: displayName]

    private let identity: HardwareIdentity
    private let crypto: CryptoEngine
    private var displayNameProvider: () -> String
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connections: [String: NWConnection] = [:] // peerPIN -> connection
    private var discoveredPeers: [String: String] = [:] // peerPIN -> displayName
    private var pendingBuffers: [ObjectIdentifier: Data] = [:]
    private let queue = DispatchQueue(label: "com.whiteberry.lan", qos: .userInitiated)
    private var isRunning = false

    public init(identity: HardwareIdentity, crypto: CryptoEngine, displayNameProvider: @escaping () -> String) {
        self.identity = identity
        self.crypto = crypto
        self.displayNameProvider = displayNameProvider
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        startListener()
        startBrowser()
    }

    public func stop() {
        isRunning = false
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        for conn in connections.values {
            conn.cancel()
        }
        connections.removeAll()
        discoveredPeers.removeAll()
        onPeersChanged?([:])
    }

    public func hasConnectedPeer(_ pin: String) -> Bool {
        connections[pin.uppercased()]?.state == .ready
    }

    public func send(_ frame: WireFrame, to pin: String) -> Bool {
        let key = pin.uppercased()
        guard let conn = connections[key], conn.state == .ready else { return false }
        sendFrame(frame, over: conn)
        return true
    }

    private func startListener() {
        do {
            let params = NWParameters.tcp
            params.includePeerToPeer = true
            let listener = try NWListener(using: params)
            let txt = NWTXTRecord([
                "pin": identity.pin,
                "name": displayNameProvider(),
                "ver": "1"
            ])
            listener.service = NWListener.Service(name: "BBM-\(identity.pin)", type: Self.serviceType, txtRecord: txt)
            listener.newConnectionHandler = { [weak self] conn in
                Task { @MainActor [weak self] in
                    self?.handleIncomingConnection(conn)
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            // Silently ignore if local network permission is temporarily denied.
        }
    }

    private func startBrowser() {
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: Self.serviceType, domain: nil)
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let browser = NWBrowser(for: descriptor, using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor [weak self] in
                self?.handleBrowseResults(results)
            }
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>) {
        var found: [String: String] = [:]
        for result in results {
            guard case let .bonjour(txt) = result.metadata else { continue }
            guard let pin = txt["pin"]?.uppercased(), pin != identity.pin else { continue }
            let name = txt["name"] ?? "BBM-\(pin)"
            found[pin] = name
            if connections[pin] == nil {
                connect(to: result.endpoint, peerPIN: pin)
            }
        }
        discoveredPeers = found
        onPeersChanged?(found)
    }

    private func connect(to endpoint: NWEndpoint, peerPIN: String) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch state {
                case .ready:
                    self.connections[peerPIN] = conn
                    self.sendHelloFrame(over: conn)
                    self.receiveLoop(on: conn, knownPIN: peerPIN)
                case .failed, .cancelled:
                    if self.connections[peerPIN] === conn {
                        self.connections.removeValue(forKey: peerPIN)
                    }
                    self.pendingBuffers.removeValue(forKey: ObjectIdentifier(conn))
                default:
                    break
                }
            }
        }
        conn.start(queue: queue)
    }

    private func handleIncomingConnection(_ conn: NWConnection) {
        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch state {
                case .ready:
                    self.sendHelloFrame(over: conn)
                    self.receiveLoop(on: conn, knownPIN: nil)
                case .failed, .cancelled:
                    self.pendingBuffers.removeValue(forKey: ObjectIdentifier(conn))
                    self.connections = self.connections.filter { $0.value !== conn }
                default:
                    break
                }
            }
        }
        conn.start(queue: queue)
    }

    private func sendHelloFrame(over conn: NWConnection) {
        let payload = PresencePayload(
            pin: identity.pin,
            displayName: displayNameProvider(),
            statusMessage: "",
            availability: Availability.available.rawValue,
            nowPlaying: nil,
            avatarDigest: nil,
            signingPubKey: crypto.signingPublicKeyBase64,
            agreementPubKey: crypto.agreementPublicKeyBase64,
            online: true,
            lastSeen: Int64(Date().timeIntervalSince1970 * 1000)
        )
        let frame = WireFrame(
            type: .presence,
            from: identity.pin,
            payload: WireFrame.encodePayload(payload)
        )
        sendFrame(frame, over: conn)
    }

    /// Length-prefixed TCP framing: `[uint32 big-endian length][UTF-8 JSON WireFrame]`.
    private func sendFrame(_ frame: WireFrame, over conn: NWConnection) {
        guard let body = try? JSONEncoder().encode(frame) else { return }
        var len = UInt32(body.count).bigEndian
        var packet = Data(bytes: &len, count: 4)
        packet.append(body)
        conn.send(content: packet, completion: .contentProcessed { _ in })
    }

    private func receiveLoop(on conn: NWConnection, knownPIN: String?) {
        let key = ObjectIdentifier(conn)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let content, !content.isEmpty {
                    var buf = self.pendingBuffers[key] ?? Data()
                    buf.append(content)
                    while buf.count >= 4 {
                        let length = buf.prefix(4).withUnsafeBytes {
                            UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self))
                        }
                        guard length <= 4_194_304 else {
                            conn.cancel()
                            return
                        }
                        guard buf.count >= 4 + Int(length) else { break }
                        let jsonData = buf.subdata(in: 4..<(4 + Int(length)))
                        buf.removeFirst(4 + Int(length))
                        if let frame = try? JSONDecoder().decode(WireFrame.self, from: jsonData) {
                            if let sender = frame.from?.uppercased(), sender != self.identity.pin {
                                self.connections[sender] = conn
                            } else if let knownPIN {
                                self.connections[knownPIN] = conn
                            }
                            self.onFrameReceived?(frame, true)
                        }
                    }
                    self.pendingBuffers[key] = buf
                }
                if isComplete || error != nil {
                    conn.cancel()
                    return
                }
                self.receiveLoop(on: conn, knownPIN: knownPIN)
            }
        }
    }
}
