import SwiftUI

public struct ChatsListView: View {
    @EnvironmentObject var store: BBMStore
    @Binding var showBroadcast: Bool
    @Binding var showAddContact: Bool

    private var filteredThreads: [ChatThread] {
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.threads }
        return store.threads.filter {
            $0.title.lowercased().contains(q) ||
            $0.id.lowercased().contains(q) ||
            $0.lastMessagePreview.lowercased().contains(q)
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(BB10Theme.textMuted)
                    TextField("Search chats or PIN...", text: $store.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(BB10Theme.textPrimary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(BB10Theme.obsidian)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(BB10Theme.metalBorder, lineWidth: 1))

                Button {
                    showBroadcast = true
                } label: {
                    Image(systemName: "megaphone.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(BB10Theme.electricBlue)
                        .frame(width: 28, height: 28)
                        .background(BB10Theme.raisedCard)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("Send BBM Broadcast message")
            }
            .padding(10)

            Divider().background(BB10Theme.metalBorder)

            if filteredThreads.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 28))
                        .foregroundStyle(BB10Theme.textMuted)
                    Text("No conversations yet")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(BB10Theme.textSecondary)
                    Button("Invite by PIN") { showAddContact = true }
                        .buttonStyle(.borderedProminent)
                        .tint(BB10Theme.electricBlue)
                    Spacer()
                }
                .padding()
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredThreads) { thread in
                            threadRow(thread)
                        }
                    }
                    .padding(6)
                }
            }
        }
        .background(BB10Theme.charcoal)
    }

    private func threadRow(_ thread: ChatThread) -> some View {
        let isSelected = store.selectedThreadID == thread.id
        let contact = store.contacts.first { $0.pin == thread.id }
        let group = thread.isGroup ? store.groups.first { $0.threadID == thread.id } : nil

        return Button {
            store.selectedThreadID = thread.id
            store.markThreadRead(thread.id)
        } label: {
            HStack(spacing: 10) {
                BBMAvatarView(
                    emoji: thread.isGroup ? (group?.iconEmoji ?? "👥") : (contact?.avatarEmoji ?? "👤"),
                    availability: thread.isGroup ? nil : (contact?.isOnline == true ? contact?.availability : .offline),
                    size: 40,
                    imageData: contact?.avatarData
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if thread.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(BB10Theme.electricBlue)
                        }
                        Text(thread.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BB10Theme.textPrimary)
                            .lineLimit(1)
                        if contact?.isLANPeer == true {
                            Text("LAN")
                                .font(.system(size: 8, weight: .black))
                                .foregroundStyle(BB10Theme.readGreen)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(BB10Theme.readGreen.opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                        }
                        Spacer()
                        Text(shortTime(thread.lastActivity))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(BB10Theme.textMuted)
                    }

                    HStack(spacing: 5) {
                        if thread.peerIsTyping {
                            Text("is writing a message...")
                                .font(.system(size: 11.5).italic())
                                .foregroundStyle(BB10Theme.electricBlue)
                                .lineLimit(1)
                        } else {
                            if thread.lastMessageOutgoing, let st = thread.lastMessageStatus {
                                StatusTickView(status: st, compact: true)
                            }
                            Text(thread.lastMessagePreview.isEmpty ? "Tap to chat" : thread.lastMessagePreview)
                                .font(.system(size: 11.5))
                                .foregroundStyle(thread.lastMessagePreview == "PING!!!" ? BB10Theme.pingRed : BB10Theme.textSecondary)
                                .fontWeight(thread.lastMessagePreview == "PING!!!" ? .bold : .regular)
                                .lineLimit(1)
                        }
                        Spacer()
                        if thread.isMuted {
                            Image(systemName: "bell.slash.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(BB10Theme.textMuted)
                        }
                        if thread.unreadCount > 0 {
                            Text("\(thread.unreadCount)")
                                .font(.system(size: 10, weight: .black))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(BB10Theme.electricBlue)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
            .padding(8)
            .background(isSelected ? BB10Theme.electricBlue.opacity(0.17) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? BB10Theme.electricBlue.opacity(0.45) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(thread.isPinned ? "Unpin Chat" : "Pin Chat") { store.togglePinThread(thread.id) }
            Button(thread.isMuted ? "Unmute" : "Mute") { store.toggleMuteThread(thread.id) }
            Button("Mark Read") { store.markThreadRead(thread.id) }
        }
    }

    private func shortTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeStyle = .short
        return f.string(from: date)
    }
}
