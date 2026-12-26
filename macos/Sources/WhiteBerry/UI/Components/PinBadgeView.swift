import SwiftUI
import AppKit

/// Displays an immutable 8-character hardware-derived BBM PIN pill with one-click copy feedback.
public struct PinBadgeView: View {
    public let pin: String
    public var isVerified: Bool = false
    public var compact: Bool = false

    @State private var copied = false

    public init(pin: String, isVerified: Bool = false, compact: Bool = false) {
        self.pin = pin
        self.isVerified = isVerified
        self.compact = compact
    }

    public var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(pin, forType: .string)
            withAnimation(.easeInOut(duration: 0.15)) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                withAnimation { copied = false }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isVerified ? "checkmark.shield.fill" : "cpu")
                    .font(.system(size: compact ? 9 : 11, weight: .semibold))
                    .foregroundStyle(isVerified ? BB10Theme.readGreen : BB10Theme.electricBlue)

                if !compact {
                    Text("PIN:")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(BB10Theme.textMuted)
                }

                Text(copied ? "COPIED!" : pin)
                    .font(.system(size: compact ? 10 : 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(copied ? BB10Theme.readGreen : BB10Theme.textPrimary)
            }
            .padding(.horizontal, compact ? 6 : 9)
            .padding(.vertical, compact ? 2 : 4)
            .background(BB10Theme.obsidian.opacity(0.85))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(copied ? BB10Theme.readGreen.opacity(0.7) : BB10Theme.metalBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help("Click to copy immutable hardware BBM PIN")
    }
}

/// Classic circular BBM avatar with availability status ring dot.
public struct BBMAvatarView: View {
    public let emoji: String
    public var availability: Availability? = nil
    public var size: CGFloat = 40
    public var imageData: Data? = nil

    public init(emoji: String, availability: Availability? = nil, size: CGFloat = 40, imageData: Data? = nil) {
        self.emoji = emoji
        self.availability = availability
        self.size = size
        self.imageData = imageData
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let imageData, let nsImage = NSImage(data: imageData) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [BB10Theme.raisedCard, BB10Theme.obsidian],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Text(emoji)
                            .font(.system(size: size * 0.48))
                    }
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .stroke(BB10Theme.metalBorder, lineWidth: 1)
            )

            if let availability {
                Circle()
                    .fill(availability.color)
                    .frame(width: max(9, size * 0.26), height: max(9, size * 0.26))
                    .overlay(Circle().stroke(BB10Theme.obsidian, lineWidth: 1.5))
                    .offset(x: 2, y: 2)
            }
        }
    }
}
