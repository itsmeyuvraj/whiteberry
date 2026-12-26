import SwiftUI

public struct ContentView: View {
    @EnvironmentObject var store: BBMStore
    @State private var shakeValue: CGFloat = 0
    @State private var showAddContact = false
    @State private var showBroadcast = false
    @State private var showQRModal = false

    public init() {}

    public var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                topMetallicBar

                HStack(spacing: 0) {
                    SidebarRailView()
                    Divider().background(BB10Theme.metalBorder)

                    Group {
                        switch store.activeTab {
                        case .chats:
                            HStack(spacing: 0) {
                                ChatsListView(showBroadcast: $showBroadcast, showAddContact: $showAddContact)
                                    .frame(width: 285)
                                Divider().background(BB10Theme.metalBorder)
                                ChatDetailView()
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        case .contacts:
                            ContactsView(showAddContact: $showAddContact)
                        case .groups:
                            GroupsView()
                        case .feeds:
                            FeedsView()
                        case .channels:
                            ChannelsView()
                        case .profile:
                            ProfileView(showQRModal: $showQRModal)
                        case .settings:
                            SettingsView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(BB10Theme.obsidian)
                }
            }
            .modifier(PingShakeEffect(animatableData: shakeValue))

            if let banner = store.activeBannerText {
                HStack(spacing: 8) {
                    Image(systemName: banner.contains("PING") ? "bell.and.waves.left.and.right.fill" : "bolt.fill")
                        .foregroundStyle(banner.contains("PING") ? BB10Theme.pingRed : BB10Theme.electricBlue)
                    Text(banner)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(BB10Theme.textPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(BB10Theme.raisedCard.opacity(0.96))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(banner.contains("PING") ? BB10Theme.pingRed : BB10Theme.electricBlue, lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                .padding(.top, 52)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .background(BB10Theme.obsidian)
        .onChange(of: store.pingShakeToken) { _, _ in
            withAnimation(.linear(duration: 0.48)) {
                shakeValue += 1
            }
        }
        .sheet(isPresented: $showAddContact) {
            AddContactSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showBroadcast) {
            BroadcastSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showQRModal) {
            MyQRCodeSheet()
                .environmentObject(store)
        }
    }

    private var topMetallicBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Text("🫐")
                    .font(.system(size: 15))
                Text("BBM SILICON")
                    .font(.system(size: 12.5, weight: .black, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(BB10Theme.textPrimary)
                Text("arm64")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(BB10Theme.electricBlue)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(BB10Theme.electricBlue.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            PinBadgeView(pin: store.hardwareIdentity.pin, isVerified: store.crypto.secureEnclaveActive)

            Spacer()

            // Live Transport Indicator (LAN Bonjour + WebSocket Relay)
            HStack(spacing: 8) {
                if !store.lanPeers.isEmpty {
                    Label("\(store.lanPeers.count) LAN", systemImage: "wifi")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(BB10Theme.readGreen)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(BB10Theme.readGreen.opacity(0.12))
                        .clipShape(Capsule())
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(relayColor)
                        .frame(width: 7, height: 7)
                    Text(store.relayState.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(BB10Theme.textSecondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(BB10Theme.obsidian.opacity(0.65))
                .clipShape(Capsule())
                .help(store.relayErrorMessage ?? "Relay server status")
            }

            Button {
                showQRModal = true
            } label: {
                Image(systemName: "qrcode")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BB10Theme.textSecondary)
                    .padding(5)
                    .background(BB10Theme.raisedCard)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Show my immutable BBM PIN barcode")

            Button {
                showAddContact = true
            } label: {
                Label("Invite", systemImage: "person.badge.plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(BB10Theme.electricBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(BB10Theme.metalSheen)
        .overlay(alignment: .bottom) {
            Rectangle().fill(BB10Theme.metalBorder).frame(height: 1)
        }
    }

    private var relayColor: Color {
        switch store.relayState {
        case .connected: return BB10Theme.readGreen
        case .connecting: return BB10Theme.awayAmber
        case .disconnected: return BB10Theme.textMuted
        }
    }
}
