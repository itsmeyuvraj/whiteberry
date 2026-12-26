import SwiftUI

/// Classic BBM emoticon picker popover.
public struct EmojiPickerView: View {
    public let onSelect: (String) -> Void

    private let items: [String] = [
        "😀", "😄", "😂", "🤣", "😊", "😎", "😍", "😘",
        "🤔", "🙄", "😮", "😢", "😭", "😡", "🤯", "😴",
        "👍", "👎", "👏", "🙏", "🤝", "💪", "🔥", "⚡",
        "❤️", "💙", "💯", "🎉", "🚀", "☕", "🎧", "🫐",
        "💻", "📱", "🔒", "⏱", "🎤", "📸", "✨", "✅"
    ]

    public init(onSelect: @escaping (String) -> Void) {
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("BBM Emoticons")
                .font(.caption.weight(.bold))
                .foregroundStyle(BB10Theme.textSecondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 4), count: 8), spacing: 6) {
                ForEach(items, id: \.self) { emoji in
                    Button {
                        onSelect(emoji)
                    } label: {
                        Text(emoji)
                            .font(.system(size: 19))
                            .frame(width: 30, height: 30)
                            .background(BB10Theme.raisedCard.opacity(0.6))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(BB10Theme.charcoal)
    }
}
