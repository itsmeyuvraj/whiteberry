import SwiftUI

/// Iconic vertical BB10 navigation rail with unread & pending invite badges.
public struct SidebarRailView: View {
    @EnvironmentObject var store: BBMStore

    public init() {}

    public var body: some View {
        VStack(spacing: 6) {
            Button {
                store.activeTab = .profile
            } label: {
                BBMAvatarView(
                    emoji: store.profile.avatarEmoji,
                    availability: store.profile.availability,
                    size: 38,
                    imageData: store.profile.avatarData
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .help("My Profile & Hardware PIN")

            railButton(tab: .chats, icon: "bubble.left.and.bubble.right.fill", label: "Chats", badge: store.totalUnreadCount)
            railButton(tab: .contacts, icon: "person.2.fill", label: "Contacts", badge: store.pendingInvites.filter { !$0.isOutgoing }.count)
            railButton(tab: .groups, icon: "person.3.fill", label: "Groups", badge: 0)
            railButton(tab: .feeds, icon: "bolt.horizontal.fill", label: "Feeds", badge: 0)
            railButton(tab: .channels, icon: "antenna.radiowaves.left.and.right", label: "Channels", badge: 0)

            Spacer()

            railButton(tab: .profile, icon: "cpu.fill", label: "PIN", badge: 0)
            railButton(tab: .settings, icon: "gearshape.fill", label: "Settings", badge: 0)
                .padding(.bottom, 10)
        }
        .frame(width: 64)
        .background(BB10Theme.charcoal)
    }

    private func railButton(tab: BBMStore.RailTab, icon: String, label: String, badge: Int) -> some View {
        let isSelected = store.activeTab == tab
        return Button {
            store.activeTab = tab
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 3) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isSelected ? BB10Theme.electricBlue : BB10Theme.textSecondary)
                    Text(label)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(isSelected ? BB10Theme.textPrimary : BB10Theme.textMuted)
                }
                .frame(width: 52, height: 48)
                .background(isSelected ? BB10Theme.electricBlue.opacity(0.16) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .leading) {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(BB10Theme.electricBlue)
                            .frame(width: 3, height: 24)
                            .offset(x: -4)
                    }
                }

                if badge > 0 {
                    Text("\(min(badge, 99))")
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(BB10Theme.pingRed)
                        .clipShape(Capsule())
                        .offset(x: 2, y: -2)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
