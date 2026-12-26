import SwiftUI

/// Iconic BBM delivery status badges: Clock (sending), Grey check (S), Electric Blue D (Delivered),
/// Emerald Green R (Read), Red ! (Failed).
public struct StatusTickView: View {
    public let status: MessageDeliveryStatus
    public var compact: Bool = false

    public init(status: MessageDeliveryStatus, compact: Bool = false) {
        self.status = status
        self.compact = compact
    }

    public var body: some View {
        switch status {
        case .sending:
            Image(systemName: "clock")
                .font(.system(size: compact ? 9 : 10, weight: .semibold))
                .foregroundStyle(BB10Theme.textMuted)
        case .sent:
            Image(systemName: "checkmark")
                .font(.system(size: compact ? 9 : 10, weight: .bold))
                .foregroundStyle(BB10Theme.textSecondary)
        case .delivered:
            badge(letter: "D", color: BB10Theme.electricBlue)
        case .read:
            badge(letter: "R", color: BB10Theme.readGreen)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: compact ? 10 : 11))
                .foregroundStyle(BB10Theme.pingRed)
        case .retracted:
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: compact ? 9 : 10))
                .foregroundStyle(BB10Theme.textMuted)
        }
    }

    private func badge(letter: String, color: Color) -> some View {
        Text(letter)
            .font(.system(size: compact ? 8.5 : 9.5, weight: .black, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: compact ? 14 : 16, height: compact ? 14 : 16)
            .background(color)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}
