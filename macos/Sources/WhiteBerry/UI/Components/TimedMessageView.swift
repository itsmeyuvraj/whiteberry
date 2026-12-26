import SwiftUI

/// BBM's signature Timed (Disappearing) Message bubble: stays blurred behind a shield
/// until revealed, counts down in real time, then self-destructs.
public struct TimedMessageView: View {
    public let message: BBMMessage
    public let onReveal: () -> Void

    @State private var remaining: Int = 0
    private let tick = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    public var body: some View {
        Group {
            if message.isExpired {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(BB10Theme.textMuted)
                    Text("Timed message expired")
                        .italic()
                        .foregroundStyle(BB10Theme.textMuted)
                }
            } else if message.isRevealed || message.isOutgoing {
                VStack(alignment: .leading, spacing: 5) {
                    Text(message.text)
                        .foregroundStyle(BB10Theme.textPrimary)
                    HStack(spacing: 5) {
                        Image(systemName: "timer")
                            .font(.system(size: 10))
                        Text(message.isRevealed ? "Self-destructs in \(max(0, remaining))s" : "Timed (\(message.timerSeconds ?? 0)s)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(BB10Theme.awayAmber)
                }
            } else {
                Button(action: onReveal) {
                    HStack(spacing: 8) {
                        Image(systemName: "eye.slash.fill")
                            .foregroundStyle(BB10Theme.awayAmber)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Timed Message (\(message.timerSeconds ?? 5)s)")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(BB10Theme.textPrimary)
                            Text("Click to reveal & start countdown")
                                .font(.system(size: 10))
                                .foregroundStyle(BB10Theme.textSecondary)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear { updateRemaining() }
        .onReceive(tick) { _ in updateRemaining() }
    }

    private func updateRemaining() {
        guard let total = message.timerSeconds, let start = message.revealStartedAt else {
            remaining = message.timerSeconds ?? 0
            return
        }
        let elapsed = Int(Date().timeIntervalSince(start))
        remaining = max(0, total - elapsed)
    }
}
