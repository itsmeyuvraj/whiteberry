import SwiftUI
import AppKit
import UniformTypeIdentifiers

public struct ChatDetailView: View {
    @EnvironmentObject var store: BBMStore
    @StateObject private var recorder = VoiceNoteRecorder()

    @State private var draftText = ""
    @State private var selectedTimer = 0 // 0=off, 1, 5, 15, 30, 60
    @State private var showEmoji = false
    @State private var replyTo: BBMMessage?
    @State private var editingMessage: BBMMessage?
    @State private var showSearch = false
    @State private var chatSearch = ""
    @State private var showSecuritySheet = false
    @State private var isDropTargeted = false

    private let timerChoices = [0, 1, 5, 15, 30, 60]

    private var activeThread: ChatThread? {
        store.threads.first { $0.id == store.selectedThreadID }
    }

    private var activeContact: BBMContact? {
        guard let tid = store.selectedThreadID, !tid.hasPrefix("group:") else { return nil }
        return store.contacts.first { $0.pin == tid }
    }

    private var threadMessages: [BBMMessage] {
        guard let tid = store.selectedThreadID else { return [] }
        let list = store.messages[tid] ?? []
        let q = chatSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return list }
        return list.filter { $0.text.lowercased().contains(q) }
    }

    public var body: some View {
        if let thread = activeThread {
            VStack(spacing: 0) {
                chatHeader(thread)
                if showSearch {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(BB10Theme.textMuted)
                        TextField("Filter messages in this chat...", text: $chatSearch)
                            .textFieldStyle(.plain)
                        if !chatSearch.isEmpty {
                            Button("Clear") { chatSearch = "" }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(BB10Theme.slatePanel)
                    Divider().background(BB10Theme.metalBorder)
                }

                // Classic BBM Message Canvas
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(threadMessages) { msg in
                                messageRow(msg, isGroup: thread.isGroup)
                                    .id(msg.id)
                            }
                            if thread.peerIsTyping {
                                HStack {
                                    Text("\(thread.title) is writing a message...")
                                        .font(.system(size: 11.5).italic())
                                        .foregroundStyle(BB10Theme.electricBlue)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5)
                                        .background(BB10Theme.slatePanel)
                                        .clipShape(Capsule())
                                    Spacer()
                                }
                            }
                        }
                        .padding(16)
                    }
                    .onChange(of: threadMessages.count) { _, _ in
                        if let lastID = threadMessages.last?.id {
                            withAnimation { proxy.scrollTo(lastID, anchor: .bottom) }
                        }
                    }
                }
                .background(
                    ZStack {
                        BB10Theme.obsidian
                        if isDropTargeted {
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(BB10Theme.electricBlue, style: StrokeStyle(lineWidth: 2, dash: [6]))
                                .padding(10)
                                .overlay(
                                    Text("Drop image or file to send encrypted")
                                        .font(.headline)
                                        .foregroundStyle(BB10Theme.electricBlue)
                                )
                        }
                    }
                )
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleFileDrop(providers, threadID: thread.id)
                }

                composerArea(thread)
            }
            .sheet(isPresented: $showSecuritySheet) {
                if let contact = activeContact {
                    SecurityVerificationSheet(contact: contact)
                        .environmentObject(store)
                }
            }
        } else {
            VStack(spacing: 14) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 42))
                    .foregroundStyle(BB10Theme.electricBlue.opacity(0.6))
                Text("Select a BBM conversation")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(BB10Theme.textSecondary)
                Text("End-to-end encrypted with X25519 • AES-256-GCM • Ed25519")
                    .font(.caption)
                    .foregroundStyle(BB10Theme.textMuted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(BB10Theme.obsidian)
        }
    }

    private func chatHeader(_ thread: ChatThread) -> some View {
        HStack(spacing: 10) {
            BBMAvatarView(
                emoji: thread.isGroup ? "👥" : (activeContact?.avatarEmoji ?? "👤"),
                availability: activeContact.map { $0.isOnline ? $0.availability : .offline },
                size: 36,
                imageData: activeContact?.avatarData
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(thread.title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(BB10Theme.textPrimary)
                    if let c = activeContact {
                        PinBadgeView(pin: c.pin, isVerified: c.isVerified, compact: true)
                    }
                }
                if let c = activeContact {
                    Text(c.nowPlaying.isEmpty ? (c.statusMessage.isEmpty ? c.availability.label : c.statusMessage) : "🎵 \(c.nowPlaying)")
                        .font(.system(size: 11))
                        .foregroundStyle(c.nowPlaying.isEmpty ? BB10Theme.textSecondary : BB10Theme.electricBlue)
                        .lineLimit(1)
                } else {
                    Text("BBM Group Conversation")
                        .font(.system(size: 11))
                        .foregroundStyle(BB10Theme.textSecondary)
                }
            }

            Spacer()

            if !thread.isGroup {
                Button {
                    store.sendPing(to: thread.id)
                } label: {
                    Text("PING!!!")
                        .font(.system(size: 11, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(BB10Theme.pingRed)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("p", modifiers: .command)
                .help("Send classic BBM PING!!! shake & alert (⌘P)")
            }

            if activeContact != nil {
                Button {
                    showSecuritySheet = true
                } label: {
                    Image(systemName: activeContact?.isVerified == true ? "checkmark.shield.fill" : "shield")
                        .foregroundStyle(activeContact?.isVerified == true ? BB10Theme.readGreen : BB10Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Verify E2EE safety number")
            }

            Button {
                showSearch.toggle()
            } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(showSearch ? BB10Theme.electricBlue : BB10Theme.textSecondary)
            }
            .buttonStyle(.plain)

            Button {
                store.toggleMuteThread(thread.id)
            } label: {
                Image(systemName: thread.isMuted ? "bell.slash.fill" : "bell.fill")
                    .foregroundStyle(BB10Theme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(BB10Theme.charcoal)
        .overlay(alignment: .bottom) {
            Rectangle().fill(BB10Theme.metalBorder).frame(height: 1)
        }
    }

    private func messageRow(_ msg: BBMMessage, isGroup: Bool) -> some View {
        VStack(alignment: msg.isOutgoing ? .trailing : .leading, spacing: 3) {
            HStack(alignment: .bottom, spacing: 8) {
                if msg.isOutgoing { Spacer(minLength: 60) }

                VStack(alignment: msg.isOutgoing ? .trailing : .leading, spacing: 4) {
                    if isGroup && !msg.isOutgoing {
                        Text(store.contactName(for: msg.senderPIN))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(BB10Theme.electricBlue)
                    }

                    if let preview = msg.replyToPreview, !preview.isEmpty {
                        Text("↩ \(preview)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.white.opacity(0.75))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.24))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }

                    bubbleContent(msg)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(bubbleBackground(msg))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(msg.kind == .ping ? BB10Theme.pingRed.opacity(0.8) : BB10Theme.metalBorder.opacity(msg.isOutgoing ? 0.25 : 0.9), lineWidth: 1)
                        )
                        .contextMenu {
                            Button("Reply") { replyTo = msg }
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(msg.text, forType: .string)
                            }
                            if msg.isOutgoing && msg.status != .retracted {
                                Button("Edit") {
                                    editingMessage = msg
                                    draftText = msg.text
                                }
                                Button("Retract Message", role: .destructive) {
                                    store.retractMessage(msg)
                                }
                            }
                            Divider()
                            ForEach(["👍", "❤️", "😂", "🔥", "💯"], id: \.self) { emoji in
                                Button("React \(emoji)") { store.toggleReaction(emoji, on: msg) }
                            }
                        }

                    // Reactions row
                    if !msg.reactions.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(msg.reactions.keys.sorted(), id: \.self) { emoji in
                                let count = msg.reactions[emoji]?.count ?? 0
                                Button {
                                    store.toggleReaction(emoji, on: msg)
                                } label: {
                                    Text("\(emoji) \(count)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(BB10Theme.raisedCard)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Metadata: time + LAN tag + classic BBM D/R ticks
                    HStack(spacing: 5) {
                        if msg.isEdited {
                            Text("edited")
                                .font(.system(size: 9).italic())
                                .foregroundStyle(BB10Theme.textMuted)
                        }
                        if msg.viaLAN {
                            Text("LAN")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(BB10Theme.readGreen)
                        }
                        Text(formatTime(msg.timestamp))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(BB10Theme.textMuted)
                        if msg.isOutgoing {
                            StatusTickView(status: msg.status)
                        }
                    }
                }

                if !msg.isOutgoing { Spacer(minLength: 60) }
            }
        }
    }

    @ViewBuilder
    private func bubbleContent(_ msg: BBMMessage) -> some View {
        if msg.status == .retracted {
            Text("Message retracted")
                .font(.system(size: 12.5).italic())
                .foregroundStyle(BB10Theme.textMuted)
        } else if msg.kind == .ping {
            Text("PING!!!")
                .font(.system(size: 14, weight: .black, design: .rounded))
                .tracking(1.4)
                .foregroundStyle(BB10Theme.pingRed)
        } else if msg.timerSeconds != nil {
            TimedMessageView(message: msg) {
                store.revealTimedMessage(msg)
            }
        } else if msg.kind == .voiceNote {
            VoiceNoteBubbleView(attachment: msg.attachment, fallbackText: msg.text)
        } else if msg.kind == .broadcast {
            VStack(alignment: .leading, spacing: 3) {
                Label("BROADCAST", systemImage: "megaphone.fill")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(BB10Theme.awayAmber)
                Text(msg.text)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
            }
        } else if msg.kind == .contactCard, let pin = msg.sharedPINCard {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.rectangle.fill")
                    .font(.title3)
                    .foregroundStyle(BB10Theme.electricBlue)
                VStack(alignment: .leading) {
                    Text(msg.text).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    Text("Click invite to add \(pin)").font(.caption2).foregroundStyle(BB10Theme.textSecondary)
                }
            }
        } else {
            Text(msg.text)
                .font(.system(size: 13))
                .foregroundStyle(msg.isOutgoing ? Color.white : BB10Theme.textPrimary)
                .textSelection(.enabled)
        }
    }

    private func bubbleBackground(_ msg: BBMMessage) -> AnyShapeStyle {
        if msg.kind == .ping {
            return AnyShapeStyle(BB10Theme.pingRed.opacity(0.16))
        }
        if msg.isOutgoing && msg.status != .retracted {
            return AnyShapeStyle(BB10Theme.outgoingBubble)
        }
        return AnyShapeStyle(BB10Theme.incomingBubble)
    }

    private func composerArea(_ thread: ChatThread) -> some View {
        VStack(spacing: 6) {
            if let rep = replyTo {
                HStack {
                    Text("Replying to: \(rep.text)")
                        .font(.caption)
                        .foregroundStyle(BB10Theme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Button { replyTo = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
            }
            if editingMessage != nil {
                HStack {
                    Text("Editing message...")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BB10Theme.awayAmber)
                    Spacer()
                    Button("Cancel") { editingMessage = nil; draftText = "" }.buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
            }

            HStack(spacing: 8) {
                Button {
                    showEmoji.toggle()
                } label: {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 16))
                        .foregroundStyle(BB10Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showEmoji) {
                    EmojiPickerView { emoji in
                        draftText.append(emoji)
                        showEmoji = false
                    }
                }

                // Attachment picker
                Button {
                    pickFileAndSend(threadID: thread.id)
                } label: {
                    Image(systemName: "paperclip")
                        .font(.system(size: 15))
                        .foregroundStyle(BB10Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Send encrypted image or file")

                // Contact PIN Card share
                Menu {
                    Button("Share My PIN Card (\(store.hardwareIdentity.pin))") {
                        store.sendContactCard(to: thread.id, pin: store.hardwareIdentity.pin)
                    }
                    Divider()
                    ForEach(store.contacts) { c in
                        Button("Share \(c.effectiveName) (\(c.pin))") {
                            store.sendContactCard(to: thread.id, pin: c.pin)
                        }
                    }
                } label: {
                    Image(systemName: "person.text.rectangle")
                        .font(.system(size: 14))
                        .foregroundStyle(BB10Theme.textSecondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Share BBM Contact PIN card")

                // Timed disappearing message selector
                Menu {
                    ForEach(timerChoices, id: \.self) { sec in
                        Button(sec == 0 ? "Timer: Off" : "Disappear in \(sec)s") {
                            selectedTimer = sec
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "timer")
                        if selectedTimer > 0 {
                            Text("\(selectedTimer)s").font(.system(size: 10, weight: .bold))
                        }
                    }
                    .foregroundStyle(selectedTimer > 0 ? BB10Theme.awayAmber : BB10Theme.textSecondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Timed disappearing message")

                // Text input or live recording bar
                if recorder.isRecording {
                    HStack(spacing: 8) {
                        Circle().fill(BB10Theme.pingRed).frame(width: 8, height: 8)
                        Text(String(format: "Recording Voice Note... %.1fs", recorder.elapsedSeconds))
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(BB10Theme.textPrimary)
                        Spacer()
                        Button("Cancel") { recorder.cancel() }
                            .buttonStyle(.plain)
                            .foregroundStyle(BB10Theme.textMuted)
                        Button("Send") {
                            if let rec = recorder.stop() {
                                store.sendVoiceNote(to: thread.id, audioURL: rec.url, duration: rec.duration)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(BB10Theme.electricBlue)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(BB10Theme.obsidian)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    TextField("Write a BBM message...", text: $draftText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(BB10Theme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(BB10Theme.obsidian)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(BB10Theme.metalBorder, lineWidth: 1))
                        .onChange(of: draftText) { _, newVal in
                            if !newVal.isEmpty { store.notifyTyping(in: thread.id) }
                        }
                        .onSubmit {
                            sendCurrentDraft(to: thread.id)
                        }

                    Button {
                        recorder.start()
                    } label: {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(BB10Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("Record BBM Voice Note")

                    Button {
                        sendCurrentDraft(to: thread.id)
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 28)
                            .background(draftText.trimmingCharacters(in: .whitespaces).isEmpty ? BB10Theme.raisedCard : BB10Theme.electricBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .background(BB10Theme.charcoal)
        .overlay(alignment: .top) {
            Rectangle().fill(BB10Theme.metalBorder).frame(height: 1)
        }
    }

    private func sendCurrentDraft(to threadID: String) {
        if let editing = editingMessage {
            store.editMessage(editing, newText: draftText)
            editingMessage = nil
        } else {
            store.sendTextMessage(
                to: threadID,
                text: draftText,
                timerSeconds: selectedTimer > 0 ? selectedTimer : nil,
                replyTo: replyTo
            )
            replyTo = nil
        }
        draftText = ""
    }

    private func pickFileAndSend(threadID: String) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            store.sendFileAttachment(to: threadID, fileURL: url, isHD: true)
        }
    }

    private func handleFileDrop(_ providers: [NSItemProvider], threadID: String) -> Bool {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    Task { @MainActor in
                        store.sendFileAttachment(to: threadID, fileURL: url)
                    }
                }
            }
        }
        return true
    }

    private func formatTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeStyle = .short
        return f.string(from: date)
    }
}
