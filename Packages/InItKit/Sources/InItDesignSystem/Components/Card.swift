import SwiftUI

/// The basic surface. Soft radius, hairline border, gentle shadow.
public struct Card<Content: View>: View {
    private let content: Content
    private let padding: CGFloat
    private let tinted: Bool
    @Environment(\.colors) private var colors

    public init(padding: CGFloat = Spacing.lg, tinted: Bool = false, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.tinted = tinted
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tinted ? colors.surfaceTinted : colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: 1)
            }
            .shadow(color: colors.shadow, radius: Elevation.cardShadowRadius, y: Elevation.cardShadowY)
    }
}

// Previews use the SwiftUI macro plugin, which only ships with Xcode. Guarded so plain
// `swift build` on macOS (used for CI-less verification) still succeeds.
#if os(iOS)
    #Preview("Card") {
        VStack(spacing: Spacing.lg) {
            Card { Text("Plain card").font(Typography.body) }
            Card(tinted: true) { Text("Tinted card").font(Typography.body) }
        }
        .padding()
        .theme(.matcha)
    }
#endif
