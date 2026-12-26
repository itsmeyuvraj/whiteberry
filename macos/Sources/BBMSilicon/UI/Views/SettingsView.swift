import SwiftUI
import AppKit

public struct SettingsView: View {
    @EnvironmentObject var store: BBMStore
    @State private var draft: AppSettings = .default
    @State private var showClearConfirm = false

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Settings & Transport")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(BB10Theme.textPrimary)

                // Transport
                VStack(alignment: .leading, spacing: 10) {
                    Text("Dual Transport (LAN + WebSocket Relay)")
                        .font(.headline).foregroundStyle(BB10Theme.electricBlue)
                    Toggle("Enable Bonjour LAN Peer-to-Peer (_bbmsilicon._tcp)", isOn: $draft.lanDiscoveryEnabled)
                    Toggle("Enable WebSocket Relay Server (internet + offline queue)", isOn: $draft.relayEnabled)
                    TextField("Relay URL (ws:// or wss://)", text: $draft.relayURL)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .padding(8)
                        .background(BB10Theme.obsidian)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Toggle("Request key rotation on connect (only after OS wipe)", isOn: $draft.allowKeyRotationFlag)
                }
                .padding(16)
                .bb10Card()

                // Privacy & BBM behavior
                VStack(alignment: .leading, spacing: 10) {
                    Text("Privacy & Classic BBM Features")
                        .font(.headline).foregroundStyle(BB10Theme.electricBlue)
                    Toggle("Send Read Receipts (R badge)", isOn: $draft.showReadReceipts)
                    Toggle("Send Typing Indicators ('is writing a message...')", isOn: $draft.showTypingIndicators)
                    Toggle("Classic BBM Sound Effects & PING!!! Haptics", isOn: $draft.soundEffectsEnabled)
                    Toggle("Native macOS Notifications", isOn: $draft.launchNotifications)
                    Toggle("Auto-download Encrypted Media", isOn: $draft.autoDownloadMedia)
                }
                .padding(16)
                .bb10Card()

                // Actions
                HStack(spacing: 12) {
                    Button("Save & Reconnect") {
                        store.applySettings(draft)
                        store.showBanner("Settings applied — reconnecting transports")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BB10Theme.electricBlue)

                    Button("Export Local Backup (JSON)") {
                        guard let data = store.exportBackupData() else { return }
                        let panel = NSSavePanel()
                        panel.nameFieldStringValue = "bbm-silicon-backup-\(store.hardwareIdentity.pin).json"
                        if panel.runModal() == .OK, let url = panel.url {
                            try? data.write(to: url)
                            store.showBanner("Backup exported successfully")
                        }
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Button("Clear Demo / Local Data", role: .destructive) {
                        showClearConfirm = true
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(20)
        }
        .background(BB10Theme.obsidian)
        .onAppear { draft = store.settings }
        .alert("Clear all local chats, groups, and contacts?", isPresented: $showClearConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { store.clearDemoData() }
        } message: {
            Text("Your hardware-derived BBM PIN (\(store.hardwareIdentity.pin)) will NOT change.")
        }
    }
}
