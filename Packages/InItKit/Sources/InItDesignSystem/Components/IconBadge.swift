import SwiftUI

/// The soft colours a badge can take. Chosen by meaning at the call site (a goal's category, a
/// kind of challenge), never by raw hue.
public enum BadgeTint: String, Sendable, CaseIterable {
    case green
    case mint
    case butter
    case sky
    case coral
    case lavender
    case neutral
}

/// A symbol on a soft pea-shaped ground. The recurring small illustration for goals, interests,
/// tracking sources and challenge kinds: more character than a bare icon, quieter than a picture.
public struct IconBadge: View {
    private let systemImage: String
    private let tint: BadgeTint
    private let size: CGFloat
    private let isSelected: Bool
    @Environment(\.colors) private var colors

    public init(systemImage: String, tint: BadgeTint = .green, size: CGFloat = Size.iconBadge, isSelected: Bool = false) {
        self.systemImage = systemImage
        self.tint = tint
        self.size = size
        self.isSelected = isSelected
    }

    public var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(isSelected ? colors.textOnAccent : colors.accentStrong)
            .frame(width: size, height: size * 0.94)
            .background(isSelected ? colors.accent : ground, in: PeaBodyShape())
            .accessibilityHidden(true)
    }

    private var ground: Color {
        switch tint {
        case .green: colors.accentSoft
        case .mint: colors.highlightSoft
        case .butter: colors.butter.opacity(0.7)
        case .sky: colors.sky.opacity(0.75)
        case .coral: colors.coral.opacity(0.45)
        case .lavender: colors.lavender.opacity(0.75)
        case .neutral: colors.surfaceTinted
        }
    }
}

/// Milo's face reduced to a glyph: a pea with two eyes and a smile, in a single colour.
/// Used where a symbol is expected (the Milo tab) instead of a generic sparkle.
public struct PeaGlyph: View {
    private let size: CGFloat
    private let filled: Bool

    public init(size: CGFloat = 24, filled: Bool = true) {
        self.size = size
        self.filled = filled
    }

    public var body: some View {
        ZStack {
            if filled {
                PeaBodyShape().frame(width: size, height: size * 0.92)
            } else {
                PeaBodyShape().strokeBorder(lineWidth: size * 0.085).frame(width: size, height: size * 0.92)
            }
            Group {
                Ellipse().frame(width: size * 0.1, height: size * 0.15).offset(x: -size * 0.16, y: -size * 0.07)
                Ellipse().frame(width: size * 0.1, height: size * 0.15).offset(x: size * 0.16, y: -size * 0.07)
                Smile().stroke(style: StrokeStyle(lineWidth: size * 0.07, lineCap: .round))
                    .frame(width: size * 0.22, height: size * 0.07)
                    .offset(y: size * 0.12)
            }
            // On a filled pea the face is cut out; on an outlined one it is drawn in.
            .blendMode(filled ? .destinationOut : .normal)
        }
        .compositingGroup()
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

#if os(iOS)
    #Preview("Badges") {
        HStack(spacing: Spacing.md) {
            ForEach(BadgeTint.allCases, id: \.self) { IconBadge(systemImage: "figure.run", tint: $0) }
            IconBadge(systemImage: "book", isSelected: true)
            PeaGlyph(size: 28)
            PeaGlyph(size: 28, filled: false)
        }
        .padding()
        .theme(.matcha)
    }
#endif
