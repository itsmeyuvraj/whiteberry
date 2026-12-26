import SwiftUI

public struct ContactsView: View {
    @EnvironmentObject var store: BBMStore
    @Binding var showAddContact: Bool
    @State private var search = ""
    @State private var editingContact: BBMContact?

    private var filtered: [BBMContact] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.contacts }
        return store.contacts.filter {
            $0.effectiveName.lowercased().contains(q) || $0.pin.lowercased().contains(q)
        }
    }

    private var groupedCategories: [(String, [BBMContact])] {
        let dict = Dictionary(grouping: filtered, by: { $0.category })
        return dict.keys.sorted().map { ($0, dict[$0] ?? []) }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("BBM Contacts")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(BB10Theme.textPrimary)
                        Text("\(store.contacts.filter { $0.isOnline }.count) online • \(store.contacts.count) total")
                            .font(.caption)
                            .foregroundStyle(BB10Theme.textSecondary)
                    }
                    Spacer()
                    TextField("Filter name or PIN...", text: $search)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(width: 210)
                        .background(BB10Theme.charcoal)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(BB10Theme.metalBorder, lineWidth: 1))
                    Button {
                        showAddContact = true
                    } label: {
                        Label("Add by PIN", systemImage: "person.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BB10Theme.electricBlue)
                }

                // Pending Invites
                if !store.pendingInvites.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PENDING INVITATIONS")
                            .font(.system(size: 10.5, weight: .black))
                            .foregroundStyle(BB10Theme.awayAmber)
                        ForEach(store.pendingInvites) { inv in
                            HStack(spacing: 12) {
                                BBMAvatarView(emoji: "📨", size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(inv.displayName).font(.callout.weight(.semibold)).foregroundStyle(BB10Theme.textPrimary)
                                        PinBadgeView(pin: inv.fromPIN, compact: true)
                                    }
                                    Text(inv.isOutgoing ? "Outgoing invite waiting for acceptance" : inv.message)
                                        .font(.caption)
                                        .foregroundStyle(BB10Theme.textSecondary)
                                }
                                Spacer()
                                if !inv.isOutgoing {
                                    Button("Accept") { store.respondToInvite(inv, accept: true) }
                                        .buttonStyle(.borderedProminent)
                                        .tint(BB10Theme.readGreen)
                                    Button("Ignore") { store.respondToInvite(inv, accept: false) }
                                        .buttonStyle(.bordered)
                                } else {
                                    Text("Sent").font(.caption.weight(.semibold)).foregroundStyle(BB10Theme.textMuted)
                                }
                            }
                            .padding(10)
                            .bb10Card()
                        }
                    }
                }

                // Categorized Contact Cards
                ForEach(groupedCategories, id: \.0) { category, members in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(category.uppercased())
                            .font(.system(size: 10.5, weight: .black))
                            .tracking(0.8)
                            .foregroundStyle(BB10Theme.electricBlue)

                        ForEach(members) { contact in
                            HStack(spacing: 12) {
                                BBMAvatarView(
                                    emoji: contact.avatarEmoji,
                                    availability: contact.isOnline ? contact.availability : .offline,
                                    size: 42,
                                    imageData: contact.avatarData
                                )
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(contact.effectiveName)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(BB10Theme.textPrimary)
                                        PinBadgeView(pin: contact.pin, isVerified: contact.isVerified, compact: true)
                                        if contact.isLANPeer {
                                            Text("LAN P2P")
                                                .font(.system(size: 8.5, weight: .black))
                                                .foregroundStyle(BB10Theme.readGreen)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(BB10Theme.readGreen.opacity(0.14))
                                                .clipShape(Capsule())
                                        }
                                        if contact.isBlocked {
                                            Text("BLOCKED")
                                                .font(.system(size: 8.5, weight: .black))
                                                .foregroundStyle(BB10Theme.pingRed)
                                        }
                                    }
                                    Text(contact.nowPlaying.isEmpty ? contact.statusMessage : "🎵 \(contact.nowPlaying)")
                                        .font(.caption)
                                        .foregroundStyle(contact.nowPlaying.isEmpty ? BB10Theme.textSecondary : BB10Theme.electricBlue)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button("Chat") {
                                    store.selectedThreadID = contact.pin
                                    store.activeTab = .chats
                                    store.markThreadRead(contact.pin)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(BB10Theme.bbmBlueDeep)

                                Menu {
                                    Button("Rename / Category") { editingContact = contact }
                                    Button(contact.isVerified ? "Unverify Key" : "Mark Verified") { store.toggleVerifyContact(contact.pin) }
                                    Button(contact.isMuted ? "Unmute" : "Mute") { store.toggleMuteThread(contact.pin) }
                                    Divider()
                                    Button(contact.isBlocked ? "Unblock" : "Block Contact", role: .destructive) {
                                        store.toggleBlockContact(contact.pin)
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundStyle(BB10Theme.textSecondary)
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                            }
                            .padding(10)
                            .bb10Card()
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(BB10Theme.obsidian)
        .sheet(item: $editingContact) { c in
            EditContactSheet(contact: c)
                .environmentObject(store)
        }
    }
}
