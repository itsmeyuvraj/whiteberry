import Foundation

/// WebSocket relay client implementing Ed25519 challenge-response authentication,
/// automatic reconnect with exponential backoff, and encrypted blob upload/download.
@MainActor
public final class RelayClient {
    public var onConnectionStateChanged: ((ConnectionState, String?) -> Void)?
    public var onFrameReceived: ((WireFrame) -> Void)?
    public var onAuthSucceeded: ((AuthOKPayload) -> Void)?

    private let identity: HardwareIdentity
    private let crypto: CryptoEngine
    private var profileProvider: () -> UserProfile
    private var relayURLString: String = "ws://localhost:8443/ws"
    private var allowKeyRotation: Bool = false

    private var session: URLSession?
    private var webSocket: URLSessionWebSocketTask?
    private var reconnectTask: Task<Void, Never>?
    private var isManuallyStopped = true
    private var reconnectAttempts = 0

    public init(identity: HardwareIdentity, crypto: CryptoEngine, profileProvider: @escaping () -> UserProfile) {
        self.identity = identity
        self.crypto = crypto
        self.profileProvider = profileProvider
    }

    public func connect(urlString: String, allowKeyRotation: Bool = false) {
        self.relayURLString = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        self.allowKeyRotation = allowKeyRotation
        self.isManuallyStopped = false
        self.reconnectAttempts = 0
        openSocket()
    }

    public func disconnect() {
        isManuallyStopped = true
        reconnectTask?.cancel()
        reconnectTask = nil
        webSocket?.cancel(with: .normalClosure, reason: nil)
        webSocket = nil
        onConnectionStateChanged?(.disconnected, nil)
    }

    public func send(_ frame: WireFrame) -> Bool {
        guard let ws = webSocket, ws.state == .running else { return false }
        guard let data = try? JSONEncoder().encode(frame),
              let text = String(data: data, encoding: .utf8) else {
            return false
        }
        ws.send(.string(text)) { _ in }
        return true
    }

    /// Uploads an AES-256-GCM encrypted blob to the relay's `/api/blobs` endpoint.
    public func uploadEncryptedBlob(_ ciphertext: Data) async throws -> String {
        let base = httpBaseURL()
        guard let url = URL(string: "\(base)/api/blobs") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.httpBody = ciphertext

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        struct UploadResp: Decodable { let blob_id: String }
        return try JSONDecoder().decode(UploadResp.self, from: data).blob_id
    }

    public func downloadEncryptedBlob(blobID: String) async throws -> Data {
        let base = httpBaseURL()
        guard let url = URL(string: "\(base)/api/blobs/\(blobID)") else {
            throw URLError(.badURL)
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private func httpBaseURL() -> String {
        guard let components = URLComponents(string: relayURLString) else { return "http://localhost:8443" }
        let scheme = (components.scheme == "wss") ? "https" : "http"
        let host = components.host ?? "localhost"
        let portPart = components.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(portPart)"
    }

    private func openSocket() {
        guard !isManuallyStopped, let url = URL(string: relayURLString) else {
            onConnectionStateChanged?(.disconnected, "Invalid relay URL")
            return
        }
        onConnectionStateChanged?(.connecting, nil)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: config)
        self.session = session

        let ws = session.webSocketTask(with: url)
        self.webSocket = ws
        ws.resume()
        receiveNext(on: ws)
    }

    private func receiveNext(on ws: URLSessionWebSocketTask) {
        ws.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, ws === self.webSocket else { return }
                switch result {
                case .failure(let error):
                    self.webSocket = nil
                    self.onConnectionStateChanged?(.disconnected, error.localizedDescription)
                    self.scheduleReconnect()
                case .success(let message):
                    if case let .string(text) = message,
                       let data = text.data(using: .utf8),
                       let frame = try? JSONDecoder().decode(WireFrame.self, from: data) {
                        self.handleIncoming(frame)
                    }
                    self.receiveNext(on: ws)
                }
            }
        }
    }

    private func handleIncoming(_ frame: WireFrame) {
        switch frame.type {
        case .authChallenge:
            guard let ch = frame.decodePayload(AuthChallengePayload.self) else { return }
            let profile = profileProvider()
            let ts = Int64(Date().timeIntervalSince1970 * 1000)
            guard let sig = try? crypto.signAuthChallenge(pin: identity.pin, nonce: ch.nonce, timestampMs: ts) else {
                onConnectionStateChanged?(.disconnected, "Failed to sign auth challenge")
                return
            }
            let authPayload = AuthResponsePayload(
                pin: identity.pin,
                displayName: profile.displayName,
                statusMessage: profile.statusMessage,
                availability: profile.availability.rawValue,
                nowPlaying: profile.shareMusicEnabled ? profile.nowPlaying : nil,
                avatarDigest: nil,
                signingPubKey: crypto.signingPublicKeyBase64,
                agreementPubKey: crypto.agreementPublicKeyBase64,
                nonce: ch.nonce,
                signature: sig,
                timestamp: ts,
                keyRotation: allowKeyRotation ? true : nil
            )
            let reply = WireFrame(type: .authResponse, from: identity.pin, payload: WireFrame.encodePayload(authPayload))
            _ = send(reply)

        case .authOK:
            reconnectAttempts = 0
            onConnectionStateChanged?(.connected, nil)
            if let ok = frame.decodePayload(AuthOKPayload.self) {
                onAuthSucceeded?(ok)
            }

        case .authError:
            let err = frame.decodePayload(WireErrorPayload.self)
            isManuallyStopped = (err?.code == "KEY_MISMATCH")
            onConnectionStateChanged?(.disconnected, err?.message ?? "Authentication failed")
            webSocket?.cancel(with: .policyViolation, reason: nil)
            webSocket = nil

        default:
            onFrameReceived?(frame)
        }
    }

    private func scheduleReconnect() {
        guard !isManuallyStopped else { return }
        reconnectTask?.cancel()
        reconnectAttempts += 1
        let delay = min(30.0, pow(1.8, Double(min(reconnectAttempts, 6))))
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.openSocket()
            }
        }
    }
}
