import SwiftUI
import AppKit

@main
struct BBMSiliconApp: App {
    @StateObject private var store = BBMStore()

    var body: some Scene {
        WindowGroup("BBM Silicon") {
            ContentView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .frame(minWidth: 940, minHeight: 620)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New BBM Chat") {
                    store.activeTab = .contacts
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandMenu("BBM") {
                Button("Chats") { store.activeTab = .chats }.keyboardShortcut("1", modifiers: .command)
                Button("Contacts") { store.activeTab = .contacts }.keyboardShortcut("2", modifiers: .command)
                Button("Groups") { store.activeTab = .groups }.keyboardShortcut("3", modifiers: .command)
                Button("Recent Updates") { store.activeTab = .feeds }.keyboardShortcut("4", modifiers: .command)
                Button("Channels") { store.activeTab = .channels }.keyboardShortcut("5", modifiers: .command)
                Divider()
                Button("Send PING!!!") {
                    if let tid = store.selectedThreadID {
                        store.sendPing(to: tid)
                    }
                }
                .keyboardShortcut("p", modifiers: .command)
            }
        }

        // macOS Menu Bar Extra with live unread count & quick availability switcher
        MenuBarExtra {
            Text("PIN: \(store.hardwareIdentity.pin)")
                .font(.monospaced(.caption)())
            Text("Unread: \(store.totalUnreadCount)")
            Divider()
            ForEach(Availability.allCases) { av in
                Button(av.label) {
                    store.updateProfile(
                        name: store.profile.displayName,
                        status: store.profile.statusMessage,
                        availability: av,
                        shareMusic: store.profile.shareMusicEnabled
                    )
                }
            }
            Divider()
            Button("Quit BBM Silicon") { NSApp.terminate(nil) }
        } label: {
            Label {
                Text(store.totalUnreadCount > 0 ? "BBM (\(store.totalUnreadCount))" : "BBM")
            } icon: {
                Image(systemName: store.totalUnreadCount > 0 ? "bubble.left.fill" : "bubble.left")
            }
        }
    }
}
