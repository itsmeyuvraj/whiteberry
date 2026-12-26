import Foundation
import Combine
import SwiftUI
import AppKit

/// Primary application state engine orchestrating identity, E2EE messaging, dual LAN/Relay networking,
/// D/R receipts, timed messages, PING!!! alerts, BBM Groups, Channels, Feeds, and persistence.
@MainActor
public final class BBMStore: ObservableObject {
    // MARK: - Navigation
    public enum RailTab: String, CaseIterable, Identifiable {
        case chats, contacts, groups, feeds, channels, profile, settings
        public var id: String { rawValue }
    }

    @Published public var activeTab: RailTab = .chats
    @Published public var selectedThreadID: String?
    @Published public var selectedGroupID: String?
    @Published public var selectedChannelPIN: String?
    @Published public var searchQuery: String = ""

    // MARK: - Identity & Connection
    public let hardwareIdentity: HardwareIdentity
    public let crypto: CryptoEngine
    public let nowPlayingMonitor = NowPlayingMonitor()
    private let database = LocalDatabase()
    private var transport: TransportManager!

    @Published public var profile: UserProfile
    @Published public var settings: AppSettings
    @Published public var relayState: ConnectionState = .disconnected
    @Published public var relayErrorMessage: String?
    @Published public var lanPeers: [String: String] = [:]

    // MARK: - Domain State
    @Published public var contacts: [BBMContact] = []
    @Published public var pendingInvites: [PendingInvite] = []
    @Published public var threads: [ChatThread] = []
    @Published public var messages: [String: [BBMMessage]] = [:]
    @Published public var groups: [BBMGroup] = []
    @Published public var channels: [BBMChannel] = []
    @Published public var feeds: [BBMFeedItem] = []

    // MARK: - Transient UI Effects
    @Published public var pingShakeToken: Int = 0
    @Published public var activeBannerText: String?
    @Published public var lastPingSentAt: Date?
    @Published public var lookupResult: LookupResultPayload?

    private var cancellables: Set<AnyCancellable> = []
    private var typingTimers: [String: Task<Void, Never>] = [:]
    private var lastOutgoingTypingSent: [String: Date] = [:]

    public var totalUnreadCount: Int {
        threads.reduce(0) { $0 + $1.unreadCount }
    }

    public init() {
        self.hardwareIdentity = HardwareIdentity.current()
        self.crypto = CryptoEngine()

        if let snap = database.load() {
            self.profile = snap.profile
            self.contacts = snap.contacts
            self.pendingInvites = snap.pendingInvites
            self.threads = snap.threads
            self.messages = snap.messages
            self.groups = snap.groups
            self.channels = snap.channels
            self.feeds = snap.feeds
            self.settings = snap.settings
        } else {
            self.profile = UserProfile(
                displayName: Host.current().localizedName ?? "Apple Silicon User",
                statusMessage: "Connected with immutable hardware PIN",
                availability: .available
            )
            self.settings = .default
            seedWelcomeData()
        }

        self.transport = TransportManager(
            identity: hardwareIdentity,
            crypto: crypto,
            profileProvider: { [weak self] in self?.profile ?? UserProfile() }
        )
        wireTransportCallbacks()
        wireNowPlaying()

        SoundEffects.shared.enabled = settings.soundEffectsEnabled
        if settings.launchNotifications {
            NotificationManager.shared.requestAuthorization()
        }
        NotificationManager.shared.updateDockBadge(unreadCount: totalUnreadCount)

        if selectedThreadID == nil {
            selectedThreadID = threads.first?.id
        }
        if selectedGroupID == nil {
            selectedGroupID = groups.first?.id
        }
        if selectedChannelPIN == nil {
            selectedChannelPIN = channels.first?.channelPIN
        }

        transport.configure(settings: settings)
    }

    // MARK: - Transport Wiring

    private func wireTransportCallbacks() {
        transport.onRelayState = { [weak self] state, err in
            self?.relayState = state
            self?.relayErrorMessage = err
        }
        transport.onLANPeers = { [weak self] peers in
            guard let self else { return }
            self.lanPeers = peers
            for i in self.contacts.indices {
                self.contacts[i].isLANPeer = peers[self.contacts[i].pin] != nil
                if self.contacts[i].isLANPeer {
                    self.contacts[i].isOnline = true
                }
            }
        }
        transport.onAuthOK = { [weak self] ok in
            guard let self else { return }
            if let list = ok.onlineContacts {
                for p in list {
                    self.applyPresence(p)
                }
            }
            if ok.queuedCount > 0 {
                self.showBanner("Delivered \(ok.queuedCount) offline message(s)")
            }
        }
        transport.onFrame = { [weak self] frame, viaLAN in
            self?.handleIncomingFrame(frame, viaLAN: viaLAN)
        }
    }

    private func wireNowPlaying() {
        nowPlayingMonitor.isEnabled = profile.shareMusicEnabled
        nowPlayingMonitor.$currentTrack
            .removeDuplicates()
            .sink { [weak self] track in
                guard let self, self.profile.shareMusicEnabled else { return }
                self.profile.nowPlaying = track
                self.broadcastProfileUpdate()
                if !track.isEmpty {
                    self.postFeedEvent(kind: .nowPlaying, content: "🎵 \(track)")
                }
                self.persist()
            }
            .store(in: &cancellables)
    }

    // MARK: - Incoming Wire Frame Handling

    private func handleIncomingFrame(_ frame: WireFrame, viaLAN: Bool) {
        let fromPIN = (frame.from ?? "").uppercased()
        guard fromPIN != hardwareIdentity.pin else { return }
        if contacts.first(where: { $0.pin == fromPIN })?.isBlocked == true {
            return
        }

        switch frame.type {
        case .presence:
            if let p = frame.decodePayload(PresencePayload.self) {
                applyPresence(p, viaLAN: viaLAN)
            }

        case .lookupResult:
            if let res = frame.decodePayload(LookupResultPayload.self) {
                lookupResult = res
            }

        case .contactInvite:
            guard let inv = frame.decodePayload(InvitePayload.self) else { return }
            guard !pendingInvites.contains(where: { $0.fromPIN == fromPIN && !$0.isOutgoing }) else { return }
            let pending = PendingInvite(
                id: frame.id,
                fromPIN: fromPIN,
                displayName: inv.displayName,
                message: inv.message,
                signingPubKey: inv.signingPubKey,
                agreementPubKey: inv.agreementPubKey,
                receivedAt: Date(timeIntervalSince1970: Double(frame.timestamp) / 1000.0),
                isOutgoing: false
            )
            pendingInvites.insert(pending, at: 0)
            showBanner("New BBM Invite from \(inv.displayName) (\(fromPIN))")
            SoundEffects.shared.playMessageReceived()
            NotificationManager.shared.notifyMessage(from: inv.displayName, body: inv.message, isPing: false)
            persist()

        case .contactResponse:
            guard let resp = frame.decodePayload(InviteResponsePayload.self) else { return }
            pendingInvites.removeAll { $0.fromPIN == fromPIN && $0.isOutgoing }
            if resp.accepted {
                upsertContact(
                    pin: fromPIN,
                    displayName: resp.displayName,
                    signingPubKey: resp.signingPubKey,
                    agreementPubKey: resp.agreementPubKey,
                    isOnline: true
                )
                ensureThread(id: fromPIN, isGroup: false, title: resp.displayName)
                showBanner("\(resp.displayName) accepted your BBM invite!")
                postFeedEvent(kind: .contactAdded, content: "Connected with \(resp.displayName) (\(fromPIN))")
            }
            persist()

        case .pingPong:
            ensureContactAndThread(pin: fromPIN)
            let msg = BBMMessage(
                id: frame.id,
                threadID: fromPIN,
                senderPIN: fromPIN,
                isOutgoing: false,
                kind: .ping,
                text: "PING!!!",
                timestamp: Date(timeIntervalSince1970: Double(frame.timestamp) / 1000.0),
                status: .delivered,
                viaLAN: viaLAN
            )
            appendMessage(msg, toThread: fromPIN)
            sendReceipt(messageID: frame.id, toPIN: fromPIN, status: "delivered")
            triggerIncomingPingAlert(from: contactName(for: fromPIN))

        case .message:
            guard let wire = frame.decodePayload(EncryptedMessageWirePayload.self) else { return }
            ensureContactAndThread(pin: fromPIN)
            let body: DecryptedMessageBody
            if let env = wire.envelope,
               let contact = contacts.first(where: { $0.pin == fromPIN }),
               !contact.signingPubKey.isEmpty,
               !contact.agreementPubKey.isEmpty,
               let plain = try? crypto.decryptEnvelope(
                env,
                messageID: frame.id,
                senderPIN: fromPIN,
                recipientPIN: hardwareIdentity.pin,
                senderSigningPubKeyB64: contact.signingPubKey,
                senderAgreementPubKeyB64: contact.agreementPubKey,
                timestampMs: frame.timestamp
               ),
               let decoded = try? JSONDecoder().decode(DecryptedMessageBody.self, from: plain) {
                body = decoded
            } else if let fallback = wire.plaintextFallback {
                body = fallback
            } else {
                body = DecryptedMessageBody(kind: .system, text: "Encrypted message (key mismatch — verify safety number)", timerSeconds: nil, replyToID: nil, replyToPreview: nil, attachment: nil, sharedPINCard: nil, locationLabel: nil, latitude: nil, longitude: nil)
            }

            let isActive = (activeTab == .chats && selectedThreadID == fromPIN && NSApp.isActive)
            let msg = BBMMessage(
                id: frame.id,
                threadID: fromPIN,
                senderPIN: fromPIN,
                isOutgoing: false,
                kind: body.kind,
                text: body.text,
                timestamp: Date(timeIntervalSince1970: Double(frame.timestamp) / 1000.0),
                status: isActive ? .read : .delivered,
                replyToID: body.replyToID,
                replyToPreview: body.replyToPreview,
                timerSeconds: body.timerSeconds,
                attachment: body.attachment,
                sharedPINCard: body.sharedPINCard,
                locationLabel: body.locationLabel,
                latitude: body.latitude,
                longitude: body.longitude,
                viaLAN: viaLAN
            )
            appendMessage(msg, toThread: fromPIN)
            sendReceipt(messageID: frame.id, toPIN: fromPIN, status: "delivered")
            if isActive && settings.showReadReceipts {
                sendReceipt(messageID: frame.id, toPIN: fromPIN, status: "read")
            }
            if !isMuted(threadID: fromPIN) {
                SoundEffects.shared.playMessageReceived()
                NotificationManager.shared.notifyMessage(from: contactName(for: fromPIN), body: body.text, isPing: false)
            }

        case .receipt:
            guard let r = frame.decodePayload(ReceiptPayload.self) else { return }
            updateMessageStatus(messageID: r.messageID, newStatus: MessageDeliveryStatus(rawValue: r.status) ?? .delivered, readerPIN: fromPIN)

        case .typing:
            guard let t = frame.decodePayload(TypingPayload.self) else { return }
            setPeerTyping(threadID: fromPIN, isTyping: t.isTyping)

        case .retract:
            guard let ret = frame.decodePayload(RetractPayload.self) else { return }
            retractLocalMessage(messageID: ret.messageID, threadID: fromPIN)

        case .edit:
            guard let ed = frame.decodePayload(EditPayload.self) else { return }
            editLocalMessage(messageID: ed.messageID, threadID: fromPIN, newText: ed.newText)

        case .groupSync:
            guard let gs = frame.decodePayload(GroupSyncPayload.self) else { return }
            handleIncomingGroupSync(gs, fromPIN: fromPIN, frameID: frame.id, timestamp: frame.timestamp)

        case .channelPost:
            guard let cp = frame.decodePayload(ChannelPostPayload.self) else { return }
            handleIncomingChannelPost(cp, fromPIN: fromPIN, timestamp: frame.timestamp)

        case .channelComment:
            guard let cc = frame.decodePayload(ChannelCommentPayload.self) else { return }
            appendChannelComment(cc, fromPIN: fromPIN)

        case .feedEvent:
            guard let fe = frame.decodePayload(FeedEventPayload.self) else { return }
            let item = BBMFeedItem(
                id: frame.id,
                actorPIN: fromPIN,
                actorName: fe.actorName,
                actorEmoji: fe.actorEmoji,
                kind: fe.kind,
                content: fe.content,
                likes: [],
                timestamp: Date(timeIntervalSince1970: Double(frame.timestamp) / 1000.0)
            )
            feeds.insert(item, at: 0)
            persist()

        default:
            break
        }
    }

    // MARK: - Messaging Actions

    public func sendTextMessage(
        to threadID: String,
        text: String,
        timerSeconds: Int? = nil,
        replyTo: BBMMessage? = nil
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let body = DecryptedMessageBody(
            kind: .text,
            text: trimmed,
            timerSeconds: timerSeconds.flatMap { $0 > 0 ? $0 : nil },
            replyToID: replyTo?.id,
            replyToPreview: replyTo.map { String($0.text.prefix(80)) },
            attachment: nil,
            sharedPINCard: nil,
            locationLabel: nil,
            latitude: nil,
            longitude: nil
        )
        sendBody(body, to: threadID)
        SoundEffects.shared.playMessageSent()
    }

    public func sendPing(to threadID: String) {
        guard !threadID.hasPrefix("group:") else { return }
        if let last = lastPingSentAt, Date().timeIntervalSince(last) < 1.5 {
            showBanner("PING!!! cooldown — wait a second")
            return
        }
        lastPingSentAt = .now
        let msg = BBMMessage(
            threadID: threadID,
            senderPIN: hardwareIdentity.pin,
            isOutgoing: true,
            kind: .ping,
            text: "PING!!!",
            status: .sending,
            viaLAN: transport.lan.hasConnectedPeer(threadID)
        )
        appendMessage(msg, toThread: threadID)
        let frame = WireFrame(id: msg.id, type: .pingPong, from: hardwareIdentity.pin, to: threadID)
        let sent = transport.send(frame)
        if sent {
            updateMessageStatus(messageID: msg.id, newStatus: msg.viaLAN ? .delivered : .sent)
        }
        pingShakeToken += 1
        SoundEffects.shared.playPingAlert()
        persist()
    }

    public func sendVoiceNote(to threadID: String, audioURL: URL, duration: Double) {
        guard let raw = try? Data(contentsOf: audioURL) else { return }
        let localURL = try? database.saveAttachmentData(raw, fileName: audioURL.lastPathComponent)
        Task {
            var blobID: String?
            var keyB64: String?
            var sha: String?
            if let enc = try? CryptoEngine.encryptBlob(raw) {
                keyB64 = enc.keyB64
                sha = enc.sha256Hex
                blobID = try? await transport.relay.uploadEncryptedBlob(enc.ciphertext)
            }
            let att = MessageAttachment(
                blobID: blobID,
                encryptionKeyB64: keyB64,
                fileName: audioURL.lastPathComponent,
                mimeType: "audio/mp4",
                sizeBytes: raw.count,
                durationSeconds: duration,
                localPath: localURL?.path ?? audioURL.path,
                sha256Hex: sha
            )
            let body = DecryptedMessageBody(
                kind: .voiceNote,
                text: "🎤 Voice Note (\(formatDuration(duration)))",
                timerSeconds: nil,
                replyToID: nil,
                replyToPreview: nil,
                attachment: att,
                sharedPINCard: nil,
                locationLabel: nil,
                latitude: nil,
                longitude: nil
            )
            self.sendBody(body, to: threadID)
            SoundEffects.shared.playMessageSent()
        }
    }

    public func sendFileAttachment(to threadID: String, fileURL: URL, isHD: Bool = false) {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }
        guard let raw = try? Data(contentsOf: fileURL) else { return }
        let fileName = fileURL.lastPathComponent
        let isImage = ["png", "jpg", "jpeg", "heic", "webp", "gif"].contains(fileURL.pathExtension.lowercased())
        let localURL = try? database.saveAttachmentData(raw, fileName: fileName)
        Task {
            var blobID: String?
            var keyB64: String?
            var sha: String?
            if let enc = try? CryptoEngine.encryptBlob(raw) {
                keyB64 = enc.keyB64
                sha = enc.sha256Hex
                blobID = try? await transport.relay.uploadEncryptedBlob(enc.ciphertext)
            }
            let att = MessageAttachment(
                blobID: blobID,
                encryptionKeyB64: keyB64,
                fileName: fileName,
                mimeType: isImage ? "image/\(fileURL.pathExtension.lowercased())" : "application/octet-stream",
                sizeBytes: raw.count,
                localPath: localURL?.path,
                sha256Hex: sha,
                isHD: isHD
            )
            let body = DecryptedMessageBody(
                kind: isImage ? .image : .file,
                text: isImage ? (isHD ? "🖼 HD Photo: \(fileName)" : "🖼 Photo: \(fileName)") : "📎 \(fileName)",
                timerSeconds: nil,
                replyToID: nil,
                replyToPreview: nil,
                attachment: att,
                sharedPINCard: nil,
                locationLabel: nil,
                latitude: nil,
                longitude: nil
            )
            self.sendBody(body, to: threadID)
            SoundEffects.shared.playMessageSent()
        }
    }

    public func sendContactCard(to threadID: String, pin: String) {
        let name = contactName(for: pin)
        let body = DecryptedMessageBody(
            kind: .contactCard,
            text: "BBM Contact: \(name) (\(pin))",
            timerSeconds: nil,
            replyToID: nil,
            replyToPreview: nil,
            attachment: nil,
            sharedPINCard: pin,
            locationLabel: nil,
            latitude: nil,
            longitude: nil
        )
        sendBody(body, to: threadID)
    }

    public func sendBroadcast(toPINs pins: [String], text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !pins.isEmpty else { return }
        for pin in pins {
            let body = DecryptedMessageBody(
                kind: .broadcast,
                text: trimmed,
                timerSeconds: nil,
                replyToID: nil,
                replyToPreview: nil,
                attachment: nil,
                sharedPINCard: nil,
                locationLabel: nil,
                latitude: nil,
                longitude: nil
            )
            sendBody(body, to: pin)
        }
        showBanner("Broadcast sent to \(pins.count) contact(s)")
        SoundEffects.shared.playMessageSent()
    }

    public func notifyTyping(in threadID: String) {
        guard settings.showTypingIndicators, !threadID.hasPrefix("group:") else { return }
        let now = Date()
        if let last = lastOutgoingTypingSent[threadID], now.timeIntervalSince(last) < 2.2 { return }
        lastOutgoingTypingSent[threadID] = now
        let frame = WireFrame(
            type: .typing,
            from: hardwareIdentity.pin,
            to: threadID,
            payload: WireFrame.encodePayload(TypingPayload(isTyping: true, threadID: threadID))
        )
        _ = transport.send(frame, queueIfOffline: false)
    }

    public func retractMessage(_ msg: BBMMessage) {
        guard msg.isOutgoing else { return }
        retractLocalMessage(messageID: msg.id, threadID: msg.threadID)
        if !msg.threadID.hasPrefix("group:") {
            let frame = WireFrame(
                type: .retract,
                from: hardwareIdentity.pin,
                to: msg.threadID,
                payload: WireFrame.encodePayload(RetractPayload(messageID: msg.id))
            )
            _ = transport.send(frame)
        }
    }

    public func editMessage(_ msg: BBMMessage, newText: String) {
        guard msg.isOutgoing, !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        editLocalMessage(messageID: msg.id, threadID: msg.threadID, newText: newText)
        if !msg.threadID.hasPrefix("group:") {
            let frame = WireFrame(
                type: .edit,
                from: hardwareIdentity.pin,
                to: msg.threadID,
                payload: WireFrame.encodePayload(EditPayload(messageID: msg.id, newText: newText))
            )
            _ = transport.send(frame)
        }
    }

    public func toggleReaction(_ emoji: String, on msg: BBMMessage) {
        guard var list = messages[msg.threadID],
              let idx = list.firstIndex(where: { $0.id == msg.id }) else { return }
        var pins = list[idx].reactions[emoji] ?? []
        if let existing = pins.firstIndex(of: hardwareIdentity.pin) {
            pins.remove(at: existing)
        } else {
            pins.append(hardwareIdentity.pin)
        }
        if pins.isEmpty {
            list[idx].reactions.removeValue(forKey: emoji)
        } else {
            list[idx].reactions[emoji] = pins
        }
        messages[msg.threadID] = list
        persist()
    }

    public func revealTimedMessage(_ msg: BBMMessage) {
        guard let seconds = msg.timerSeconds, seconds > 0, !msg.isExpired else { return }
        guard var list = messages[msg.threadID],
              let idx = list.firstIndex(where: { $0.id == msg.id }) else { return }
        list[idx].isRevealed = true
        list[idx].revealStartedAt = .now
        messages[msg.threadID] = list
        if !msg.isOutgoing && settings.showReadReceipts {
            sendReceipt(messageID: msg.id, toPIN: msg.senderPIN, status: "read")
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            await MainActor.run {
                self?.expireTimedMessage(messageID: msg.id, threadID: msg.threadID)
            }
        }
        persist()
    }

    public func markThreadRead(_ threadID: String) {
        guard let tIdx = threads.firstIndex(where: { $0.id == threadID }) else { return }
        threads[tIdx].unreadCount = 0
        NotificationManager.shared.updateDockBadge(unreadCount: totalUnreadCount)

        if !threadID.hasPrefix("group:"), settings.showReadReceipts, var list = messages[threadID] {
            var changed = false
            for i in list.indices where !list[i].isOutgoing && list[i].status != .read && list[i].timerSeconds == nil {
                list[i].status = .read
                changed = true
                sendReceipt(messageID: list[i].id, toPIN: threadID, status: "read")
            }
            if changed { messages[threadID] = list }
        }
        persist()
    }

    // MARK: - Contacts & Invites

    public func lookupPINOnRelay(_ rawPIN: String) {
        let pin = HardwareIdentity.normalizePIN(rawPIN)
        guard HardwareIdentity.isValidPIN(pin) else { return }
        lookupResult = nil
        let frame = WireFrame(
            type: .lookupPIN,
            from: hardwareIdentity.pin,
            payload: WireFrame.encodePayload(LookupPINPayload(pin: pin))
        )
        _ = transport.send(frame, queueIfOffline: false)
    }

    public func sendContactInvite(pin rawPIN: String, message: String, category: String = "Contacts") {
        let pin = HardwareIdentity.normalizePIN(rawPIN)
        guard HardwareIdentity.isValidPIN(pin), pin != hardwareIdentity.pin else {
            showBanner("Enter a valid 8-character BBM PIN")
            return
        }
        let inv = PendingInvite(
            id: UUID().uuidString,
            fromPIN: pin,
            displayName: "BBM-\(pin)",
            message: message,
            signingPubKey: "",
            agreementPubKey: "",
            receivedAt: .now,
            isOutgoing: true
        )
        pendingInvites.insert(inv, at: 0)

        let payload = InvitePayload(
            displayName: profile.displayName,
            message: message.isEmpty ? "Please add my BBM PIN!" : message,
            signingPubKey: crypto.signingPublicKeyBase64,
            agreementPubKey: crypto.agreementPublicKeyBase64
        )
        let frame = WireFrame(type: .contactInvite, from: hardwareIdentity.pin, to: pin, payload: WireFrame.encodePayload(payload))
        _ = transport.send(frame)
        showBanner("Invite sent to PIN \(pin)")
        persist()
    }

    public func respondToInvite(_ invite: PendingInvite, accept: Bool) {
        pendingInvites.removeAll { $0.id == invite.id }
        if accept {
            upsertContact(
                pin: invite.fromPIN,
                displayName: invite.displayName,
                signingPubKey: invite.signingPubKey,
                agreementPubKey: invite.agreementPubKey,
                isOnline: true
            )
            ensureThread(id: invite.fromPIN, isGroup: false, title: invite.displayName)
            postFeedEvent(kind: .contactAdded, content: "Added \(invite.displayName) (\(invite.fromPIN))")
        }
        let resp = InviteResponsePayload(
            accepted: accept,
            displayName: profile.displayName,
            signingPubKey: crypto.signingPublicKeyBase64,
            agreementPubKey: crypto.agreementPublicKeyBase64
        )
        let frame = WireFrame(type: .contactResponse, from: hardwareIdentity.pin, to: invite.fromPIN, payload: WireFrame.encodePayload(resp))
        _ = transport.send(frame)
        persist()
    }

    public func toggleVerifyContact(_ pin: String) {
        if let idx = contacts.firstIndex(where: { $0.pin == pin }) {
            contacts[idx].isVerified.toggle()
            persist()
        }
    }

    public func toggleBlockContact(_ pin: String) {
        if let idx = contacts.firstIndex(where: { $0.pin == pin }) {
            contacts[idx].isBlocked.toggle()
            persist()
        }
    }

    public func toggleMuteThread(_ threadID: String) {
        if let idx = threads.firstIndex(where: { $0.id == threadID }) {
            threads[idx].isMuted.toggle()
        }
        if let idx = contacts.firstIndex(where: { $0.pin == threadID }) {
            contacts[idx].isMuted.toggle()
        }
        persist()
    }

    public func togglePinThread(_ threadID: String) {
        if let idx = threads.firstIndex(where: { $0.id == threadID }) {
            threads[idx].isPinned.toggle()
            sortThreads()
            persist()
        }
    }

    public func updateContactNickname(pin: String, nickname: String, category: String) {
        if let idx = contacts.firstIndex(where: { $0.pin == pin }) {
            contacts[idx].nickname = nickname.isEmpty ? nil : nickname
            contacts[idx].category = category.isEmpty ? "Contacts" : category
            if let tIdx = threads.firstIndex(where: { $0.id == pin }) {
                threads[tIdx].title = contacts[idx].effectiveName
            }
            persist()
        }
    }

    // MARK: - BBM Groups

    public func createGroup(name: String, description: String, iconEmoji: String, memberPINs: [String]) {
        let members = Array(Set([hardwareIdentity.pin] + memberPINs))
        let group = BBMGroup(
            id: UUID().uuidString,
            name: name,
            description: description,
            iconEmoji: iconEmoji,
            adminPINs: [hardwareIdentity.pin],
            memberPINs: members,
            pictures: [],
            lists: [GroupChecklist(id: UUID().uuidString, title: "Shared Tasks", items: [])],
            events: [],
            createdAt: .now
        )
        groups.insert(group, at: 0)
        selectedGroupID = group.id
        ensureThread(id: group.threadID, isGroup: true, title: group.name)

        let gs = GroupSyncPayload(groupID: group.id, action: "create", memberPINs: members, plaintextJSON: encodeJSON(group))
        let frame = WireFrame(type: .groupSync, from: hardwareIdentity.pin, payload: WireFrame.encodePayload(gs))
        transport.sendBroadcast(frame)
        persist()
    }

    public func addGroupChecklistItem(groupID: String, listID: String, title: String) {
        guard let gIdx = groups.firstIndex(where: { $0.id == groupID }),
              let lIdx = groups[gIdx].lists.firstIndex(where: { $0.id == listID }),
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        groups[gIdx].lists[lIdx].items.append(GroupChecklistItem(id: UUID().uuidString, title: title, isCompleted: false, assigneePIN: hardwareIdentity.pin))
        broadcastGroupUpdate(groups[gIdx], action: "list")
        persist()
    }

    public func toggleGroupChecklistItem(groupID: String, listID: String, itemID: String) {
        guard let gIdx = groups.firstIndex(where: { $0.id == groupID }),
              let lIdx = groups[gIdx].lists.firstIndex(where: { $0.id == listID }),
              let iIdx = groups[gIdx].lists[lIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        groups[gIdx].lists[lIdx].items[iIdx].isCompleted.toggle()
        broadcastGroupUpdate(groups[gIdx], action: "list")
        persist()
    }

    public func addGroupEvent(groupID: String, title: String, location: String, startsAt: Date) {
        guard let gIdx = groups.firstIndex(where: { $0.id == groupID }) else { return }
        let ev = GroupEvent(id: UUID().uuidString, title: title, location: location, startsAt: startsAt, rsvpYes: [hardwareIdentity.pin], rsvpNo: [])
        groups[gIdx].events.append(ev)
        broadcastGroupUpdate(groups[gIdx], action: "calendar")
        persist()
    }

    public func rsvpGroupEvent(groupID: String, eventID: String, going: Bool) {
        guard let gIdx = groups.firstIndex(where: { $0.id == groupID }),
              let eIdx = groups[gIdx].events.firstIndex(where: { $0.id == eventID }) else { return }
        groups[gIdx].events[eIdx].rsvpYes.removeAll { $0 == hardwareIdentity.pin }
        groups[gIdx].events[eIdx].rsvpNo.removeAll { $0 == hardwareIdentity.pin }
        if going {
            groups[gIdx].events[eIdx].rsvpYes.append(hardwareIdentity.pin)
        } else {
            groups[gIdx].events[eIdx].rsvpNo.append(hardwareIdentity.pin)
        }
        broadcastGroupUpdate(groups[gIdx], action: "calendar")
        persist()
    }

    public func addGroupPicture(groupID: String, caption: String, fileURL: URL?) {
        guard let gIdx = groups.firstIndex(where: { $0.id == groupID }) else { return }
        var savedPath: String?
        if let fileURL, let data = try? Data(contentsOf: fileURL) {
            savedPath = try? database.saveAttachmentData(data, fileName: fileURL.lastPathComponent).path
        }
        let pic = GroupPicture(
            id: UUID().uuidString,
            uploaderPIN: hardwareIdentity.pin,
            caption: caption.isEmpty ? "Shared Photo" : caption,
            localPath: savedPath,
            placeholderColorHex: ["#008CD2", "#1B4F72", "#145A32", "#4A235A"].randomElement() ?? "#008CD2",
            likes: [],
            uploadedAt: .now
        )
        groups[gIdx].pictures.insert(pic, at: 0)
        broadcastGroupUpdate(groups[gIdx], action: "picture")
        persist()
    }

    // MARK: - BBM Channels

    public func createChannel(name: String, description: String, category: String, iconEmoji: String) {
        let chPIN = HardwareIdentity.deriveChannelPIN(creatorPIN: hardwareIdentity.pin, channelName: name)
        let ch = BBMChannel(
            channelPIN: chPIN,
            name: name,
            description: description,
            ownerPIN: hardwareIdentity.pin,
            category: category,
            iconEmoji: iconEmoji,
            subscriberCount: 1,
            isSubscribed: true,
            isOwner: true,
            posts: []
        )
        channels.insert(ch, at: 0)
        selectedChannelPIN = chPIN
        let cp = ChannelPostPayload(channelPIN: chPIN, channelName: name, action: "create", postID: nil, text: nil, mediaBlobID: nil)
        transport.sendBroadcast(WireFrame(type: .channelPost, from: hardwareIdentity.pin, payload: WireFrame.encodePayload(cp)))
        persist()
    }

    public func toggleChannelSubscription(_ channelPIN: String) {
        guard let idx = channels.firstIndex(where: { $0.channelPIN == channelPIN }) else { return }
        channels[idx].isSubscribed.toggle()
        channels[idx].subscriberCount += channels[idx].isSubscribed ? 1 : -1
        let sub = ChannelSubscribePayload(channelPIN: channelPIN, subscribe: channels[idx].isSubscribed)
        transport.sendBroadcast(WireFrame(type: .channelSubscribe, from: hardwareIdentity.pin, payload: WireFrame.encodePayload(sub)))
        persist()
    }

    public func publishChannelPost(channelPIN: String, text: String) {
        guard let idx = channels.firstIndex(where: { $0.channelPIN == channelPIN }),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let post = ChannelPost(id: UUID().uuidString, channelPIN: channelPIN, text: text, likes: [], comments: [], postedAt: .now)
        channels[idx].posts.insert(post, at: 0)
        let cp = ChannelPostPayload(channelPIN: channelPIN, channelName: channels[idx].name, action: "post", postID: post.id, text: text, mediaBlobID: nil)
        transport.sendBroadcast(WireFrame(type: .channelPost, from: hardwareIdentity.pin, payload: WireFrame.encodePayload(cp)))
        postFeedEvent(kind: .channelPost, content: "Posted to \(channels[idx].name): \(text)")
        persist()
    }

    public func toggleLikeChannelPost(channelPIN: String, postID: String) {
        guard let cIdx = channels.firstIndex(where: { $0.channelPIN == channelPIN }),
              let pIdx = channels[cIdx].posts.firstIndex(where: { $0.id == postID }) else { return }
        if let existing = channels[cIdx].posts[pIdx].likes.firstIndex(of: hardwareIdentity.pin) {
            channels[cIdx].posts[pIdx].likes.remove(at: existing)
        } else {
            channels[cIdx].posts[pIdx].likes.append(hardwareIdentity.pin)
        }
        persist()
    }

    public func addChannelComment(channelPIN: String, postID: String, text: String) {
        guard let cIdx = channels.firstIndex(where: { $0.channelPIN == channelPIN }),
              let pIdx = channels[cIdx].posts.firstIndex(where: { $0.id == postID }),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let comment = ChannelComment(id: UUID().uuidString, authorPIN: hardwareIdentity.pin, authorName: profile.displayName, text: text, postedAt: .now)
        channels[cIdx].posts[pIdx].comments.append(comment)
        let cc = ChannelCommentPayload(channelPIN: channelPIN, postID: postID, commentID: comment.id, text: text)
        transport.sendBroadcast(WireFrame(type: .channelComment, from: hardwareIdentity.pin, payload: WireFrame.encodePayload(cc)))
        persist()
    }

    // MARK: - Profile, Feeds & Settings

    public func updateProfile(name: String, status: String, availability: Availability, shareMusic: Bool, emoji: String? = nil) {
        let oldStatus = profile.statusMessage
        profile.displayName = name
        profile.statusMessage = status
        profile.availability = availability
        profile.shareMusicEnabled = shareMusic
        if let emoji { profile.avatarEmoji = emoji }
        nowPlayingMonitor.isEnabled = shareMusic
        broadcastProfileUpdate()
        if status != oldStatus && !status.isEmpty {
            postFeedEvent(kind: .statusChange, content: status)
        }
        persist()
    }

    public func toggleLikeFeedItem(_ id: String) {
        guard let idx = feeds.firstIndex(where: { $0.id == id }) else { return }
        if let existing = feeds[idx].likes.firstIndex(of: hardwareIdentity.pin) {
            feeds[idx].likes.remove(at: existing)
        } else {
            feeds[idx].likes.append(hardwareIdentity.pin)
        }
        persist()
    }

    public func applySettings(_ newSettings: AppSettings) {
        settings = newSettings
        SoundEffects.shared.enabled = newSettings.soundEffectsEnabled
        transport.configure(settings: newSettings)
        persist()
    }

    public func exportBackupData() -> Data? {
        try? database.exportJSON(makeSnapshot())
    }

    public func clearDemoData() {
        contacts.removeAll()
        pendingInvites.removeAll()
        threads.removeAll()
        messages.removeAll()
        groups.removeAll()
        channels.removeAll()
        feeds.removeAll()
        selectedThreadID = nil
        selectedGroupID = nil
        selectedChannelPIN = nil
        persist()
        showBanner("All local demo data cleared. Your immutable PIN stays \(hardwareIdentity.pin).")
    }

    // MARK: - Helpers

    public func contactName(for pin: String) -> String {
        if pin == hardwareIdentity.pin { return profile.displayName }
        return contacts.first(where: { $0.pin == pin })?.effectiveName ?? "BBM-\(pin)"
    }

    public func safetyNumber(for contact: BBMContact) -> String {
        CryptoEngine.safetyNumber(
            localPIN: hardwareIdentity.pin,
            localPubKeyB64: crypto.signingPublicKeyBase64,
            remotePIN: contact.pin,
            remotePubKeyB64: contact.signingPubKey
        )
    }

    public func showBanner(_ text: String) {
        activeBannerText = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            await MainActor.run {
                if self?.activeBannerText == text {
                    self?.activeBannerText = nil
                }
            }
        }
    }

    private func sendBody(_ body: DecryptedMessageBody, to threadID: String) {
        let msg = BBMMessage(
            threadID: threadID,
            senderPIN: hardwareIdentity.pin,
            isOutgoing: true,
            kind: body.kind,
            text: body.text,
            status: .sending,
            replyToID: body.replyToID,
            replyToPreview: body.replyToPreview,
            timerSeconds: body.timerSeconds,
            attachment: body.attachment,
            sharedPINCard: body.sharedPINCard,
            locationLabel: body.locationLabel,
            latitude: body.latitude,
            longitude: body.longitude,
            viaLAN: transport.lan.hasConnectedPeer(threadID)
        )
        appendMessage(msg, toThread: threadID)

        if threadID.hasPrefix("group:") {
            let groupID = String(threadID.dropFirst("group:".count))
            guard let group = groups.first(where: { $0.id == groupID }) else { return }
            let gs = GroupSyncPayload(groupID: groupID, action: "message", memberPINs: group.memberPINs, plaintextJSON: encodeJSON(msg))
            let frame = WireFrame(id: msg.id, type: .groupSync, from: hardwareIdentity.pin, payload: WireFrame.encodePayload(gs))
            transport.sendBroadcast(frame)
            updateMessageStatus(messageID: msg.id, newStatus: .sent)
        } else {
            let ts = Int64(msg.timestamp.timeIntervalSince1970 * 1000)
            var envelope: EncryptedEnvelope?
            var fallback: DecryptedMessageBody?
            if let contact = contacts.first(where: { $0.pin == threadID }),
               !contact.agreementPubKey.isEmpty,
               let plain = try? JSONEncoder().encode(body),
               let enc = try? crypto.encryptEnvelope(
                plaintext: plain,
                messageID: msg.id,
                senderPIN: hardwareIdentity.pin,
                recipientPIN: threadID,
                recipientAgreementPubKeyB64: contact.agreementPubKey,
                timestampMs: ts
               ) {
                envelope = enc
            } else {
                fallback = body
            }

            let wirePayload = EncryptedMessageWirePayload(
                envelope: envelope,
                plaintextFallback: fallback,
                senderSigningPubKey: crypto.signingPublicKeyBase64,
                senderAgreementPubKey: crypto.agreementPublicKeyBase64
            )
            let frame = WireFrame(
                id: msg.id,
                type: .message,
                from: hardwareIdentity.pin,
                to: threadID,
                timestamp: ts,
                payload: WireFrame.encodePayload(wirePayload)
            )
            if transport.send(frame) && msg.viaLAN {
                updateMessageStatus(messageID: msg.id, newStatus: .delivered)
            }
        }
        persist()
    }

    private func sendReceipt(messageID: String, toPIN: String, status: String) {
        let frame = WireFrame(
            type: .receipt,
            from: hardwareIdentity.pin,
            to: toPIN,
            payload: WireFrame.encodePayload(ReceiptPayload(messageID: messageID, status: status, groupID: nil))
        )
        _ = transport.send(frame)
    }

    private func broadcastProfileUpdate() {
        let p = PresencePayload(
            pin: hardwareIdentity.pin,
            displayName: profile.displayName,
            statusMessage: profile.statusMessage,
            availability: profile.availability.rawValue,
            nowPlaying: profile.shareMusicEnabled ? profile.nowPlaying : nil,
            avatarDigest: nil,
            signingPubKey: crypto.signingPublicKeyBase64,
            agreementPubKey: crypto.agreementPublicKeyBase64,
            online: profile.availability != .offline,
            lastSeen: Int64(Date().timeIntervalSince1970 * 1000)
        )
        transport.sendBroadcast(WireFrame(type: .profileUpdate, from: hardwareIdentity.pin, payload: WireFrame.encodePayload(p)))
    }

    private func postFeedEvent(kind: FeedEventKind, content: String) {
        let item = BBMFeedItem(
            id: UUID().uuidString,
            actorPIN: hardwareIdentity.pin,
            actorName: profile.displayName,
            actorEmoji: profile.avatarEmoji,
            kind: kind,
            content: content,
            likes: [],
            timestamp: .now
        )
        feeds.insert(item, at: 0)
        let payload = FeedEventPayload(kind: kind, actorName: profile.displayName, actorEmoji: profile.avatarEmoji, content: content)
        transport.sendBroadcast(WireFrame(type: .feedEvent, from: hardwareIdentity.pin, payload: WireFrame.encodePayload(payload)))
    }

    private func broadcastGroupUpdate(_ group: BBMGroup, action: String) {
        let gs = GroupSyncPayload(groupID: group.id, action: action, memberPINs: group.memberPINs, plaintextJSON: encodeJSON(group))
        transport.sendBroadcast(WireFrame(type: .groupSync, from: hardwareIdentity.pin, payload: WireFrame.encodePayload(gs)))
    }

    private func handleIncomingGroupSync(_ gs: GroupSyncPayload, fromPIN: String, frameID: String, timestamp: Int64) {
        guard let json = gs.plaintextJSON, let data = json.data(using: .utf8) else { return }
        if gs.action == "message", let incoming = try? JSONDecoder().decode(BBMMessage.self, from: data) {
            let tid = "group:\(gs.groupID)"
            let msg = BBMMessage(
                id: incoming.id,
                threadID: tid,
                senderPIN: fromPIN,
                isOutgoing: false,
                kind: incoming.kind,
                text: incoming.text,
                timestamp: Date(timeIntervalSince1970: Double(timestamp) / 1000.0),
                status: .delivered
            )
            appendMessage(msg, toThread: tid)
            SoundEffects.shared.playMessageReceived()
            return
        }
        if let group = try? JSONDecoder().decode(BBMGroup.self, from: data) {
            if let idx = groups.firstIndex(where: { $0.id == group.id }) {
                groups[idx] = group
            } else {
                groups.insert(group, at: 0)
            }
            ensureThread(id: group.threadID, isGroup: true, title: group.name)
            persist()
        }
    }

    private func handleIncomingChannelPost(_ cp: ChannelPostPayload, fromPIN: String, timestamp: Int64) {
        if let idx = channels.firstIndex(where: { $0.channelPIN == cp.channelPIN }) {
            if cp.action == "post", let text = cp.text {
                let post = ChannelPost(
                    id: cp.postID ?? UUID().uuidString,
                    channelPIN: cp.channelPIN,
                    text: text,
                    likes: [],
                    comments: [],
                    postedAt: Date(timeIntervalSince1970: Double(timestamp) / 1000.0)
                )
                channels[idx].posts.insert(post, at: 0)
                persist()
            }
        } else if cp.action == "create" {
            let ch = BBMChannel(
                channelPIN: cp.channelPIN,
                name: cp.channelName ?? cp.channelPIN,
                description: "Discovered BBM Channel",
                ownerPIN: fromPIN,
                category: "Community",
                iconEmoji: "📡",
                subscriberCount: 1,
                isSubscribed: false,
                isOwner: false,
                posts: []
            )
            channels.insert(ch, at: 0)
            persist()
        }
    }

    private func appendChannelComment(_ cc: ChannelCommentPayload, fromPIN: String) {
        guard let cIdx = channels.firstIndex(where: { $0.channelPIN == cc.channelPIN }),
              let pIdx = channels[cIdx].posts.firstIndex(where: { $0.id == cc.postID }) else { return }
        channels[cIdx].posts[pIdx].comments.append(
            ChannelComment(id: cc.commentID, authorPIN: fromPIN, authorName: contactName(for: fromPIN), text: cc.text, postedAt: .now)
        )
        persist()
    }

    private func applyPresence(_ p: PresencePayload, viaLAN: Bool = false) {
        let pin = p.pin.uppercased()
        if let idx = contacts.firstIndex(where: { $0.pin == pin }) {
            if !p.displayName.isEmpty { contacts[idx].displayName = p.displayName }
            contacts[idx].statusMessage = p.statusMessage
            contacts[idx].availability = Availability(rawValue: p.availability) ?? .offline
            contacts[idx].nowPlaying = p.nowPlaying ?? ""
            contacts[idx].isOnline = p.online || viaLAN
            if viaLAN { contacts[idx].isLANPeer = true }
            if let sk = p.signingPubKey, !sk.isEmpty { contacts[idx].signingPubKey = sk }
            if let ak = p.agreementPubKey, !ak.isEmpty { contacts[idx].agreementPubKey = ak }
            contacts[idx].lastSeen = Date(timeIntervalSince1970: Double(p.lastSeen) / 1000.0)
        }
        persist()
    }

    private func ensureContactAndThread(pin: String) {
        if !contacts.contains(where: { $0.pin == pin }) {
            upsertContact(pin: pin, displayName: "BBM-\(pin)", signingPubKey: "", agreementPubKey: "", isOnline: true)
        }
        ensureThread(id: pin, isGroup: false, title: contactName(for: pin))
    }

    private func upsertContact(pin: String, displayName: String, signingPubKey: String, agreementPubKey: String, isOnline: Bool) {
        let normalized = pin.uppercased()
        if let idx = contacts.firstIndex(where: { $0.pin == normalized }) {
            if !displayName.isEmpty { contacts[idx].displayName = displayName }
            if !signingPubKey.isEmpty { contacts[idx].signingPubKey = signingPubKey }
            if !agreementPubKey.isEmpty { contacts[idx].agreementPubKey = agreementPubKey }
            contacts[idx].isOnline = isOnline
        } else {
            contacts.append(BBMContact(
                pin: normalized,
                displayName: displayName,
                availability: isOnline ? .available : .offline,
                signingPubKey: signingPubKey,
                agreementPubKey: agreementPubKey,
                isOnline: isOnline
            ))
        }
    }

    private func ensureThread(id: String, isGroup: Bool, title: String) {
        if !threads.contains(where: { $0.id == id }) {
            threads.insert(ChatThread(
                id: id,
                isGroup: isGroup,
                title: title,
                unreadCount: 0,
                lastMessagePreview: "",
                lastMessageStatus: nil,
                lastMessageOutgoing: false,
                lastActivity: .now,
                isPinned: false,
                isMuted: false,
                draftText: "",
                peerIsTyping: false
            ), at: 0)
        }
    }

    private func appendMessage(_ msg: BBMMessage, toThread threadID: String) {
        var list = messages[threadID] ?? []
        list.append(msg)
        messages[threadID] = list

        ensureThread(id: threadID, isGroup: threadID.hasPrefix("group:"), title: threadID.hasPrefix("group:") ? (groups.first(where: { $0.threadID == threadID })?.name ?? "Group") : contactName(for: threadID))
        if let idx = threads.firstIndex(where: { $0.id == threadID }) {
            threads[idx].lastMessagePreview = msg.timerSeconds != nil ? "⏱ Timed message" : msg.text
            threads[idx].lastMessageStatus = msg.status
            threads[idx].lastMessageOutgoing = msg.isOutgoing
            threads[idx].lastActivity = msg.timestamp
            threads[idx].peerIsTyping = false
            if !msg.isOutgoing && !(activeTab == .chats && selectedThreadID == threadID && NSApp.isActive) {
                threads[idx].unreadCount += 1
            }
        }
        sortThreads()
        NotificationManager.shared.updateDockBadge(unreadCount: totalUnreadCount)
        persist()
    }

    private func updateMessageStatus(messageID: String, newStatus: MessageDeliveryStatus, readerPIN: String? = nil) {
        for (tid, var list) in messages {
            if let idx = list.firstIndex(where: { $0.id == messageID }) {
                let rank: [MessageDeliveryStatus: Int] = [.failed: 0, .sending: 1, .sent: 2, .delivered: 3, .read: 4, .retracted: 5]
                if (rank[newStatus] ?? 0) >= (rank[list[idx].status] ?? 0) {
                    list[idx].status = newStatus
                }
                if newStatus == .read, let readerPIN, !list[idx].readByPINs.contains(readerPIN) {
                    list[idx].readByPINs.append(readerPIN)
                }
                messages[tid] = list
                if let tIdx = threads.firstIndex(where: { $0.id == tid }), idx == list.count - 1 {
                    threads[tIdx].lastMessageStatus = list[idx].status
                }
                persist()
                break
            }
        }
    }

    private func retractLocalMessage(messageID: String, threadID: String) {
        guard var list = messages[threadID],
              let idx = list.firstIndex(where: { $0.id == messageID }) else { return }
        list[idx].text = "Message retracted"
        list[idx].status = .retracted
        messages[threadID] = list
        persist()
    }

    private func editLocalMessage(messageID: String, threadID: String, newText: String) {
        guard var list = messages[threadID],
              let idx = list.firstIndex(where: { $0.id == messageID }) else { return }
        list[idx].text = newText
        list[idx].isEdited = true
        messages[threadID] = list
        persist()
    }

    private func expireTimedMessage(messageID: String, threadID: String) {
        guard var list = messages[threadID],
              let idx = list.firstIndex(where: { $0.id == messageID }) else { return }
        list[idx].isExpired = true
        list[idx].text = "⏱ Timed message expired"
        messages[threadID] = list
        SoundEffects.shared.playTimedExpired()
        persist()
    }

    private func setPeerTyping(threadID: String, isTyping: Bool) {
        guard let idx = threads.firstIndex(where: { $0.id == threadID }) else { return }
        threads[idx].peerIsTyping = isTyping
        typingTimers[threadID]?.cancel()
        if isTyping {
            typingTimers[threadID] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    if let i = self?.threads.firstIndex(where: { $0.id == threadID }) {
                        self?.threads[i].peerIsTyping = false
                    }
                }
            }
        }
    }

    private func triggerIncomingPingAlert(from name: String) {
        pingShakeToken += 1
        SoundEffects.shared.playPingAlert()
        showBanner("PING!!! from \(name)")
        NotificationManager.shared.notifyMessage(from: name, body: "PING!!!", isPing: true)
    }

    private func isMuted(threadID: String) -> Bool {
        threads.first(where: { $0.id == threadID })?.isMuted == true
    }

    private func sortThreads() {
        threads.sort {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            return $0.lastActivity > $1.lastActivity
        }
    }

    private func makeSnapshot() -> LocalDatabase.Snapshot {
        LocalDatabase.Snapshot(
            profile: profile,
            contacts: contacts,
            pendingInvites: pendingInvites,
            threads: threads,
            messages: messages,
            groups: groups,
            channels: channels,
            feeds: feeds,
            settings: settings
        )
    }

    private func persist() {
        database.save(makeSnapshot())
    }

    private func encodeJSON<T: Encodable>(_ value: T) -> String? {
        let enc = JSONEncoder()
        guard let data = try? enc.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func formatDuration(_ sec: Double) -> String {
        let s = Int(sec.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: - First-Launch Showcase Data (Removable in Settings)

    private func seedWelcomeData() {
        let maya = BBMContact(
            pin: "5392A46B",
            displayName: "Maya Lin",
            statusMessage: "Testing M4 Max compile times ⚡",
            category: "Work",
            availability: .available,
            nowPlaying: "Midnight City — M83",
            avatarEmoji: "👩‍💻",
            isOnline: true,
            isVerified: true,
            isLANPeer: true
        )
        let rohan = BBMContact(
            pin: "91DA0194",
            displayName: "Rohan Mehta",
            statusMessage: "On coffee break ☕",
            category: "Friends",
            availability: .busy,
            avatarEmoji: "🎧",
            isOnline: true
        )
        let elena = BBMContact(
            pin: "FD7F5FB8",
            displayName: "Elena Park",
            statusMessage: "Shipping SwiftUI 6",
            category: "Friends",
            availability: .away,
            avatarEmoji: "🚀",
            isOnline: false,
            lastSeen: Date().addingTimeInterval(-3600 * 2)
        )
        contacts = [maya, rohan, elena]

        let sampleMsgs: [BBMMessage] = [
            BBMMessage(threadID: maya.pin, senderPIN: maya.pin, isOutgoing: false, kind: .text, text: "Welcome to BBM Silicon! Your hardware PIN is locked to this Mac's logic board.", timestamp: Date().addingTimeInterval(-360), status: .read, viaLAN: true),
            BBMMessage(threadID: maya.pin, senderPIN: hardwareIdentity.pin, isOutgoing: true, kind: .text, text: "Love the classic D / R ticks and BB10 dark charcoal UI!", timestamp: Date().addingTimeInterval(-240), status: .read, viaLAN: true),
            BBMMessage(threadID: maya.pin, senderPIN: maya.pin, isOutgoing: false, kind: .text, text: "Try hitting PING!!! or sending a timed message below.", timestamp: Date().addingTimeInterval(-120), status: .delivered, timerSeconds: 15, viaLAN: true),
            BBMMessage(threadID: maya.pin, senderPIN: maya.pin, isOutgoing: false, kind: .ping, text: "PING!!!", timestamp: Date().addingTimeInterval(-60), status: .read, viaLAN: true)
        ]
        messages[maya.pin] = sampleMsgs
        threads = [
            ChatThread(id: maya.pin, isGroup: false, title: maya.displayName, unreadCount: 1, lastMessagePreview: "PING!!!", lastMessageStatus: .read, lastMessageOutgoing: false, lastActivity: Date().addingTimeInterval(-60), isPinned: true, isMuted: false, draftText: "", peerIsTyping: false),
            ChatThread(id: rohan.pin, isGroup: false, title: rohan.displayName, unreadCount: 0, lastMessagePreview: "On coffee break ☕", lastMessageStatus: .delivered, lastMessageOutgoing: true, lastActivity: Date().addingTimeInterval(-900), isPinned: false, isMuted: false, draftText: "", peerIsTyping: false)
        ]

        let grp = BBMGroup(
            id: "silicon-team",
            name: "Apple Silicon Builders",
            description: "Local BBM Group with shared chat, pictures, lists & calendar",
            iconEmoji: "💻",
            adminPINs: [hardwareIdentity.pin, maya.pin],
            memberPINs: [hardwareIdentity.pin, maya.pin, rohan.pin, elena.pin],
            pictures: [
                GroupPicture(id: "pic-1", uploaderPIN: maya.pin, caption: "M4 Max desk setup", localPath: nil, placeholderColorHex: "#0069A3", likes: [rohan.pin], uploadedAt: Date().addingTimeInterval(-7200)),
                GroupPicture(id: "pic-2", uploaderPIN: rohan.pin, caption: "Late night relay debug", localPath: nil, placeholderColorHex: "#1E3A5F", likes: [maya.pin], uploadedAt: Date().addingTimeInterval(-3600))
            ],
            lists: [
                GroupChecklist(id: "list-1", title: "v1.0 Launch Checklist", items: [
                    GroupChecklistItem(id: "i1", title: "Verify hardware PIN across app reinstall", isCompleted: true, assigneePIN: maya.pin),
                    GroupChecklistItem(id: "i2", title: "Test Bonjour LAN offline delivery", isCompleted: true, assigneePIN: rohan.pin),
                    GroupChecklistItem(id: "i3", title: "Deploy Go WebSocket relay over TLS", isCompleted: false, assigneePIN: hardwareIdentity.pin)
                ])
            ],
            events: [
                GroupEvent(id: "ev-1", title: "BBM Silicon Demo Night", location: "Local Wi-Fi / Relay", startsAt: Date().addingTimeInterval(86400 * 2), rsvpYes: [maya.pin, hardwareIdentity.pin], rsvpNo: [])
            ],
            createdAt: Date().addingTimeInterval(-86400)
        )
        groups = [grp]
        ensureThread(id: grp.threadID, isGroup: true, title: grp.name)

        channels = [
            BBMChannel(
                channelPIN: "C00A1B2C",
                name: "BBM Silicon Official",
                description: "Release notes, hardware PIN security deep dives, and Apple Silicon tips.",
                ownerPIN: maya.pin,
                category: "Technology",
                iconEmoji: "🫐",
                subscriberCount: 1248,
                isSubscribed: true,
                isOwner: false,
                posts: [
                    ChannelPost(id: "cp-1", channelPIN: "C00A1B2C", text: "Welcome to BBM Silicon 1.0! Your 8-character PIN is derived via HKDF-SHA256 from IOKit IOPlatformSerialNumber so it never changes—even after reinstalling the app.", likes: [maya.pin, rohan.pin], comments: [
                        ChannelComment(id: "cm-1", authorPIN: rohan.pin, authorName: "Rohan Mehta", text: "Ed25519 challenge-response stops PIN spoofing cold!", postedAt: Date().addingTimeInterval(-1800))
                    ], postedAt: Date().addingTimeInterval(-3600))
                ]
            ),
            BBMChannel(
                channelPIN: "C00F4E5D",
                name: "SwiftUI Craft",
                description: "Classic BB10 design patterns ported cleanly to macOS 14+.",
                ownerPIN: elena.pin,
                category: "Design",
                iconEmoji: "🎨",
                subscriberCount: 412,
                isSubscribed: false,
                isOwner: false,
                posts: [
                    ChannelPost(id: "cp-2", channelPIN: "C00F4E5D", text: "Brushed metallic borders + electric #00A8FF accents look crisp on Liquid Retina XDR.", likes: [elena.pin], comments: [], postedAt: Date().addingTimeInterval(-86400))
                ]
            )
        ]

        feeds = [
            BBMFeedItem(id: "f1", actorPIN: maya.pin, actorName: maya.displayName, actorEmoji: maya.avatarEmoji, kind: .nowPlaying, content: "🎵 Midnight City — M83", likes: [rohan.pin], timestamp: Date().addingTimeInterval(-600)),
            BBMFeedItem(id: "f2", actorPIN: rohan.pin, actorName: rohan.displayName, actorEmoji: rohan.avatarEmoji, kind: .statusChange, content: "On coffee break ☕", likes: [], timestamp: Date().addingTimeInterval(-1800)),
            BBMFeedItem(id: "f3", actorPIN: elena.pin, actorName: elena.displayName, actorEmoji: elena.avatarEmoji, kind: .contactAdded, content: "Joined BBM Silicon with immutable PIN FD7F5FB8", likes: [maya.pin], timestamp: Date().addingTimeInterval(-7200))
        ]
    }
}
