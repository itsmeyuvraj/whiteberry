import SwiftUI

/// Classic BlackBerry OS / BB10 visual design system:
/// deep charcoal obsidian surfaces, brushed metallic borders, and electric BBM blue accents.
public enum BB10Theme {
    // Surfaces
    public static let obsidian     = Color(red: 0.051, green: 0.059, blue: 0.075) // #0D0F13
    public static let charcoal     = Color(red: 0.082, green: 0.094, blue: 0.122) // #15181F
    public static let slatePanel   = Color(red: 0.110, green: 0.129, blue: 0.165) // #1C212A
    public static let raisedCard   = Color(red: 0.145, green: 0.173, blue: 0.220) // #252C38

    // Brushed metallic strokes & highlights
    public static let metalBorder  = Color(red: 0.192, green: 0.224, blue: 0.282) // #313948
    public static let metalSheen   = LinearGradient(
        colors: [
            Color(red: 0.20, green: 0.23, blue: 0.28),
            Color(red: 0.10, green: 0.12, blue: 0.15),
            Color(red: 0.13, green: 0.15, blue: 0.19)
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    // Iconic BBM Accents
    public static let electricBlue = Color(red: 0.000, green: 0.659, blue: 1.000) // #00A8FF
    public static let bbmBlueDeep  = Color(red: 0.000, green: 0.451, blue: 0.722) // #0073B8
    public static let pingRed      = Color(red: 0.898, green: 0.224, blue: 0.208) // #E53935
    public static let readGreen    = Color(red: 0.180, green: 0.800, blue: 0.443) // #2ECC71
    public static let awayAmber    = Color(red: 0.961, green: 0.651, blue: 0.137) // #F5A623

    // Text
    public static let textPrimary   = Color(white: 0.95)
    public static let textSecondary = Color(red: 0.60, green: 0.65, blue: 0.73)
    public static let textMuted     = Color(red: 0.42, green: 0.47, blue: 0.55)

    // Incoming/Outgoing chat bubbles
    public static let incomingBubble = Color(red: 0.145, green: 0.169, blue: 0.212)
    public static let outgoingBubble = LinearGradient(
        colors: [Color(red: 0.00, green: 0.52, blue: 0.82), Color(red: 0.00, green: 0.37, blue: 0.62)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// Classic horizontal metallic shake effect triggered by incoming/outgoing `PING!!!`.
public struct PingShakeEffect: GeometryEffect {
    public var amount: CGFloat = 10
    public var shakesPerUnit: CGFloat = 4
    public var animatableData: CGFloat

    public init(animatableData: CGFloat) {
        self.animatableData = animatableData
    }

    public func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(
            CGAffineTransform(translationX: amount * sin(animatableData * .pi * shakesPerUnit), y: 0)
        )
    }
}

/// Reusable classic BB10 beveled dark card modifier.
public struct BB10CardStyle: ViewModifier {
    public var cornerRadius: CGFloat = 10
    public func body(content: Content) -> some View {
        content
            .background(BB10Theme.slatePanel)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(BB10Theme.metalBorder, lineWidth: 1)
            )
    }
}

public extension View {
    func bb10Card(cornerRadius: CGFloat = 10) -> some View {
        modifier(BB10CardStyle(cornerRadius: cornerRadius))
    }
}

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
