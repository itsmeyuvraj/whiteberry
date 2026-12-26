import SwiftUI

/// Classic BBM Channels: Channel PIN (`C00XXXXX`), subscribe/unsubscribe, broadcast posts, likes, and comments.
public struct ChannelsView: View {
    @EnvironmentObject var store: BBMStore
    @State private var showNewChannel = false
    @State private var postDraft = ""
    @State private var commentDrafts: [String: String] = [:]

    private var activeChannel: BBMChannel? {
        store.channels.first { $0.channelPIN == store.selectedChannelPIN } ?? store.channels.first
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("BBM Channels")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(BB10Theme.textPrimary)
                    Spacer()
                    Button { showNewChannel = true } label: {
                        Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(BB10Theme.electricBlue)
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                Divider().background(BB10Theme.metalBorder)

                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(store.channels) { ch in
                            let selected = ch.channelPIN == activeChannel?.channelPIN
                            Button {
                                store.selectedChannelPIN = ch.channelPIN
                            } label: {
                                HStack(spacing: 10) {
                                    BBMAvatarView(emoji: ch.iconEmoji, size: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ch.name)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(BB10Theme.textPrimary)
                                            .lineLimit(1)
                                        Text("\(ch.channelPIN) • \(ch.subscriberCount) subs")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(BB10Theme.textMuted)
                                    }
                                    Spacer()
                                    if ch.isSubscribed {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(BB10Theme.readGreen)
                                            .font(.caption)
                                    }
                                }
                                .padding(8)
                                .background(selected ? BB10Theme.electricBlue.opacity(0.18) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
            }
            .frame(width: 255)
            .background(BB10Theme.charcoal)

            Divider().background(BB10Theme.metalBorder)

            if let ch = activeChannel {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            BBMAvatarView(emoji: ch.iconEmoji, size: 48)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(ch.name).font(.title2.weight(.bold)).foregroundStyle(BB10Theme.textPrimary)
                                    PinBadgeView(pin: ch.channelPIN, compact: true)
                                }
                                Text(ch.description).font(.caption).foregroundStyle(BB10Theme.textSecondary)
                                Text("\(ch.category) • \(ch.subscriberCount) subscribers")
                                    .font(.caption2).foregroundStyle(BB10Theme.electricBlue)
                            }
                            Spacer()
                            Button(ch.isSubscribed ? "Subscribed" : "Subscribe") {
                                store.toggleChannelSubscription(ch.channelPIN)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(ch.isSubscribed ? BB10Theme.raisedCard : BB10Theme.electricBlue)
                        }
                        .padding(14)
                        .bb10Card()

                        if ch.isOwner {
                            VStack(alignment: .trailing, spacing: 8) {
                                TextEditor(text: $postDraft)
                                    .frame(height: 70)
                                    .font(.body)
                                    .scrollContentBackground(.hidden)
                                    .padding(6)
                                    .background(BB10Theme.obsidian)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                Button("Publish Post") {
                                    store.publishChannelPost(channelPIN: ch.channelPIN, text: postDraft)
                                    postDraft = ""
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(BB10Theme.electricBlue)
                            }
                            .padding(12)
                            .bb10Card()
                        }

                        ForEach(ch.posts) { post in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(post.text)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(BB10Theme.textPrimary)
                                HStack {
                                    Button {
                                        store.toggleLikeChannelPost(channelPIN: ch.channelPIN, postID: post.id)
                                    } label: {
                                        Label("\(post.likes.count)", systemImage: post.likes.contains(store.hardwareIdentity.pin) ? "heart.fill" : "heart")
                                            .foregroundStyle(post.likes.contains(store.hardwareIdentity.pin) ? BB10Theme.pingRed : BB10Theme.textSecondary)
                                    }
                                    .buttonStyle(.plain)
                                    Text("• \(post.comments.count) comments • \(post.postedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2).foregroundStyle(BB10Theme.textMuted)
                                }

                                ForEach(post.comments) { cm in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(cm.authorName + ":").font(.caption.weight(.bold)).foregroundStyle(BB10Theme.electricBlue)
                                        Text(cm.text).font(.caption).foregroundStyle(BB10Theme.textSecondary)
                                    }
                                    .padding(.leading, 8)
                                }

                                HStack {
                                    TextField("Write a comment...", text: Binding(
                                        get: { commentDrafts[post.id] ?? "" },
                                        set: { commentDrafts[post.id] = $0 }
                                    ))
                                    .textFieldStyle(.plain)
                                    .padding(6)
                                    .background(BB10Theme.obsidian)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    Button("Post") {
                                        let txt = commentDrafts[post.id] ?? ""
                                        store.addChannelComment(channelPIN: ch.channelPIN, postID: post.id, text: txt)
                                        commentDrafts[post.id] = ""
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .padding(14)
                            .bb10Card()
                        }
                    }
                    .padding(18)
                }
                .background(BB10Theme.obsidian)
            }
        }
        .sheet(isPresented: $showNewChannel) {
            NewChannelSheet().environmentObject(store)
        }
    }
}
