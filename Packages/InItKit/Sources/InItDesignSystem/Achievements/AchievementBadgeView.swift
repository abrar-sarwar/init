import SwiftUI

/// How rare a badge is. Mirrors the domain's rarity tiers without importing them: the design system
/// knows nothing about the domain.
public enum BadgeRarity: String, CaseIterable, Sendable, Hashable, Comparable {
    case common
    case uncommon
    case rare
    case epic
    case legendary

    private var rank: Int {
        switch self {
        case .common: 0
        case .uncommon: 1
        case .rare: 2
        case .epic: 3
        case .legendary: 4
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rank < rhs.rank
    }

    public var title: String {
        rawValue.capitalized
    }
}

/// Where a badge stands.
public enum BadgeState: Sendable, Hashable {
    case earned
    /// Not earned yet: a silhouette with its progress drawn around the rim.
    case locked(progress: Double)
}

/// The plate a badge's glyph sits on. Each rarity has its own silhouette, so tiers differ by shape
/// and not only by hue: a plain disc, a leaf-scalloped disc, a rounded shield, a faceted gem, a
/// twelve-point sun.
struct BadgePlate: Shape {
    let rarity: BadgeRarity

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        switch rarity {
        case .common:
            return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        case .uncommon:
            return Self.scalloped(center: center, radius: radius, lobes: 10, depth: 0.05)
        case .rare:
            return RoundedRectangle(cornerRadius: radius * 0.52, style: .continuous)
                .path(in: CGRect(x: center.x - radius * 0.94, y: center.y - radius, width: radius * 1.88, height: radius * 2))
        case .epic:
            return Self.polygon(center: center, radius: radius, sides: 8, rotation: .pi / 8)
        case .legendary:
            return Self.scalloped(center: center, radius: radius, lobes: 12, depth: 0.11, pointed: true)
        }
    }

    static func polygon(center: CGPoint, radius: CGFloat, sides: Int, rotation: CGFloat) -> Path {
        var path = Path()
        for index in 0 ..< sides {
            let angle = rotation + CGFloat(index) / CGFloat(sides) * 2 * .pi
            let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            index == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }

    static func scalloped(center: CGPoint, radius: CGFloat, lobes: Int, depth: CGFloat, pointed: Bool = false) -> Path {
        var path = Path()
        let steps = lobes * 24
        for step in 0 ... steps {
            let angle = CGFloat(step) / CGFloat(steps) * 2 * .pi - .pi / 2
            let wave = cos(CGFloat(step) / CGFloat(steps) * CGFloat(lobes) * 2 * .pi)
            let shaped = pointed ? (abs(wave) * 2 - 1) * (wave > 0 ? 1 : 1) : wave
            let r = radius * (1 - depth + depth * shaped)
            let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            step == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }
}

/// An achievement's badge: illustrated glyph on a rarity-specific plate.
///
/// - Common: matte, flat. Uncommon: a green rim and leaf-scalloped edge. Rare: glossy blue shield with a
///   highlight. Epic: a faceted lavender gem with an angled sheen. Legendary: a gold twelve-point plate
///   with a double rim and a slow shimmer.
/// - Locked: the same plate in outline with the glyph as a silhouette and the progress drawn as an arc.
/// - Motion is opt-in (`animated`) and off whenever the system asks to reduce motion.
public struct AchievementBadgeView: View {
    private let artworkID: String
    private let rarity: BadgeRarity
    private let state: BadgeState
    private let size: CGFloat
    private let animated: Bool
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @State private var sweep: CGFloat = -1

    public init(artworkID: String, rarity: BadgeRarity, state: BadgeState = .earned, size: CGFloat = 96, animated: Bool = false) {
        self.artworkID = artworkID
        self.rarity = rarity
        self.state = state
        self.size = size
        self.animated = animated
    }

    private var isLocked: Bool {
        if case .locked = state {
            return true
        }
        return false
    }

    private var moves: Bool {
        animated && !reduceMotion && !isLocked && rarity >= .epic
    }

    public var body: some View {
        ZStack {
            plate
            glyph
            if !isLocked, rarity >= .rare {
                gloss
            }
            if case let .locked(progress) = state {
                progressArc(progress)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: isLocked ? .clear : colors.palette.shadow.color.opacity(0.35), radius: size * 0.05, y: size * 0.03)
        .accessibilityHidden(true)
        .onAppear {
            guard moves else { return }
            sweep = -1
            withAnimation(.linear(duration: 3.4).repeatForever(autoreverses: false)) { sweep = 1.4 }
        }
    }

    // MARK: Material

    private struct Material {
        let top: Color
        let bottom: Color
        let rim: Color
        let ink: Color
        let detail: Color
    }

    /// The first colour from `preferred` that reads clearly (4.5:1) against both ends of the plate,
    /// else whichever of them reads best. Keeps glyphs legible in every theme and appearance.
    private func ink(on top: ColorValue, _ bottom: ColorValue, preferring preferred: [ColorValue]) -> Color {
        func worst(_ candidate: ColorValue) -> Double {
            min(candidate.contrastRatio(with: top), candidate.contrastRatio(with: bottom))
        }
        let palette = colors.palette
        let candidates = preferred + [palette.textPrimary, palette.background, palette.textOnAccent]
        return (candidates.first { worst($0) >= 4.5 } ?? candidates.max { worst($0) < worst($1) } ?? palette.textPrimary).color
    }

    private var material: Material {
        let p = colors.palette
        switch rarity {
        case .common:
            return Material(
                top: colors.surfaceTinted, bottom: colors.surfaceTinted, rim: colors.border,
                ink: ink(on: p.surfaceTinted, p.surfaceTinted, preferring: [p.accentStrong]), detail: colors.accent
            )
        case .uncommon:
            return Material(
                top: colors.accentSoft, bottom: colors.accentSoft, rim: colors.accent,
                ink: ink(on: p.accentSoft, p.accentSoft, preferring: [p.accentStrong]), detail: colors.accent
            )
        case .rare:
            return Material(
                top: colors.sky, bottom: colors.accentStrong, rim: colors.sky,
                ink: ink(on: p.sky, p.accentStrong, preferring: [p.textOnAccent]), detail: colors.sky
            )
        case .epic:
            return Material(
                top: colors.lavender, bottom: colors.accentStrong, rim: colors.lavender,
                ink: ink(on: p.lavender, p.accentStrong, preferring: [p.textOnAccent]), detail: colors.lavender
            )
        case .legendary:
            return Material(
                top: colors.butter, bottom: colors.coral, rim: colors.butter,
                ink: ink(on: p.butter, p.coral, preferring: [p.accentStrong]), detail: colors.butter
            )
        }
    }

    private var plate: some View {
        let shape = BadgePlate(rarity: rarity)
        return ZStack {
            if isLocked {
                shape.fill(colors.palette.backgroundSoft.color)
                shape.stroke(material.rim.opacity(0.5), style: StrokeStyle(lineWidth: size * 0.025, dash: [size * 0.05, size * 0.04]))
            } else {
                shape.fill(LinearGradient(colors: [material.top, material.bottom], startPoint: .top, endPoint: .bottom))
                shape.stroke(material.rim, lineWidth: size * (rarity == .common ? 0.02 : 0.03))
                if rarity == .legendary {
                    shape.scale(0.86).stroke(colors.textOnAccent.opacity(0.55), lineWidth: size * 0.014)
                }
                if rarity == .epic {
                    facets
                }
            }
        }
        .frame(width: size, height: size)
    }

    /// Faint facet lines across an epic gem.
    private var facets: some View {
        Canvas { context, canvas in
            let side = min(canvas.width, canvas.height)
            var path = Path()
            let center = CGPoint(x: side / 2, y: side / 2)
            for index in 0 ..< 8 {
                let angle = CGFloat(index) / 8 * 2 * .pi + .pi / 8
                path.move(to: center)
                path.addLine(to: CGPoint(x: center.x + cos(angle) * side / 2, y: center.y + sin(angle) * side / 2))
            }
            context.stroke(path, with: .color(colors.textOnAccent.opacity(0.14)), lineWidth: side * 0.012)
        }
        .frame(width: size, height: size)
        .clipShape(BadgePlate(rarity: .epic))
    }

    private var glyph: some View {
        Canvas { context, canvas in
            let side = min(canvas.width, canvas.height)
            let ink = isLocked ? colors.textTertiary.opacity(0.4) : material.ink
            let detail = isLocked ? colors.palette.backgroundSoft.color : material.detail
            BadgeArtwork.draw(artworkID, in: &context, side: side, ink: ink, detail: detail)
        }
        .frame(width: size, height: size)
        .scaleEffect(0.86)
    }

    /// A soft highlight across the top, and for epic and legendary a moving band when animated.
    private var gloss: some View {
        let shape = BadgePlate(rarity: rarity)
        return ZStack {
            shape.fill(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0)], startPoint: .top, endPoint: .center))
            if rarity >= .epic {
                shape.fill(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0), location: 0.35),
                            .init(color: .white.opacity(0.4), location: 0.5),
                            .init(color: .white.opacity(0), location: 0.65)
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
                .offset(x: moves ? sweep * size : size * 0.04, y: 0)
                .clipShape(shape)
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }

    private func progressArc(_ progress: Double) -> some View {
        Circle()
            .trim(from: 0, to: min(max(progress, 0), 1))
            .stroke(colors.progress, style: StrokeStyle(lineWidth: size * 0.04, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .frame(width: size * 1.0, height: size * 1.0)
            .opacity(progress > 0 ? 1 : 0)
    }
}
