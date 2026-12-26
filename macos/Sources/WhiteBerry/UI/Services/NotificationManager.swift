import Foundation
import UserNotifications
import AppKit

/// Native macOS notifications, Dock unread badge, and `PING!!!` window bounce alerts.
@MainActor
public final class NotificationManager {
    public static let shared = NotificationManager()

    private init() {}

    public func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func updateDockBadge(unreadCount: Int) {
        NSApp.dockTile.badgeLabel = unreadCount > 0 ? "\(unreadCount)" : nil
    }

    public func notifyMessage(from name: String, body: String, isPing: Bool) {
        if isPing {
            NSApp.requestUserAttention(.criticalRequest)
        } else if !NSApp.isActive {
            NSApp.requestUserAttention(.informationalRequest)
        }

        let content = UNMutableNotificationContent()
        content.title = isPing ? "PING!!! from \(name)" : name
        content.body = body
        content.sound = .default
        content.interruptionLevel = isPing ? .timeSensitive : .active

        let req = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }
}
