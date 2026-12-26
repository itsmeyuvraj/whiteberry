import SwiftUI

/// Recent Updates (BBM Feeds): timeline of contact status changes, DP updates, Now Playing music, and channel posts.
public struct FeedsView: View {
    @EnvironmentObject var store: BBMStore

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Recent Updates")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(BB10Theme.textPrimary)
                Text("Status changes, Now Playing tracks, and BBM activity across your contacts.")
                    .font(.caption)
                    .foregroundStyle(BB10Theme.textSecondary)

                ForEach(store.feeds) { item in
                    HStack(alignment: .top, spacing: 12) {
                        BBMAvatarView(emoji: item.actorEmoji, size: 40)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(item.actorName)
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(BB10Theme.textPrimary)
                                PinBadgeView(pin: item.actorPIN, compact: true)
                                Spacer()
                                Text(item.timestamp.formatted(date: .omitted, time: .shortened))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(BB10Theme.textMuted)
                            }
                            Text(item.content)
                                .font(.system(size: 13))
                                .foregroundStyle(item.kind == .nowPlaying ? BB10Theme.electricBlue : BB10Theme.textSecondary)
                            HStack(spacing: 14) {
                                Button {
                                    store.toggleLikeFeedItem(item.id)
                                } label: {
                                    Label("\(item.likes.count)", systemImage: item.likes.contains(store.hardwareIdentity.pin) ? "heart.fill" : "heart")
                                        .font(.caption)
                                        .foregroundStyle(item.likes.contains(store.hardwareIdentity.pin) ? BB10Theme.pingRed : BB10Theme.textMuted)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    store.selectedThreadID = item.actorPIN
                                    store.activeTab = .chats
                                } label: {
                                    Label("Message", systemImage: "bubble.left")
                                        .font(.caption)
                                        .foregroundStyle(BB10Theme.electricBlue)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.top, 2)
                        }
                    }
                    .padding(12)
                    .bb10Card()
                }
            }
            .padding(20)
        }
        .background(BB10Theme.obsidian)
    }
}
