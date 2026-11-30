import SwiftUI

/// How a surface sits on the page. Surfaces are flat: a card is told apart by its colour and a
/// hairline, not by a drop shadow.
public enum CardStyle: Sendable {
    /// White paper on cream. The default.
    case plain
    /// Sage. For Milo's lines and grouped supporting content.
    case tinted
    /// The quiet second background, without a border. For loose groupings.
    case soft
    /// Deep green with cream text. One per screen at most: the thing that matters most.
    case bold
    /// Pea green. Something chosen or achieved.
    case selected
}

/// The basic surface.
public struct Card<Content: View>: View {
    private let content: Content
    private let padding: CGFloat
    private let style: CardStyle
    @Environment(\.colors) private var colors

    public init(padding: CGFloat = Spacing.lg, style: CardStyle = .plain, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.style = style
        self.content = content()
    }

    public init(padding: CGFloat = Spacing.lg, tinted: Bool, @ViewBuilder content: () -> Content) {
        self.init(padding: padding, style: tinted ? .tinted : .plain, content: content)
    }

    public var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay {
                if style == .plain {
                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline)
                }
            }
    }

    private var background: Color {
        switch style {
        case .plain: colors.surface
        case .tinted: colors.surfaceTinted
        case .soft: colors.backgroundSoft
        case .bold: colors.accentStrong
        case .selected: colors.selected
        }
    }

    private var foreground: Color {
        switch style {
        case .plain, .tinted, .soft: colors.textPrimary
        case .bold: colors.textOnAccent
        case .selected: colors.textOnSelected
        }
    }
}

// Previews use the SwiftUI macro plugin, which only ships with Xcode. Guarded so plain
// `swift build` on macOS (used for CI-less verification) still succeeds.
#if os(iOS)
    #Preview("Card") {
        VStack(spacing: Spacing.lg) {
            Card { Text("Plain card").font(Typography.body) }
            Card(style: .tinted) { Text("Tinted card").font(Typography.body) }
            Card(style: .soft) { Text("Soft card").font(Typography.body) }
            Card(style: .bold) { Text("Bold card").font(Typography.body) }
            Card(style: .selected) { Text("Selected card").font(Typography.body) }
        }
        .padding()
        .theme(.matcha)
    }
#endif
