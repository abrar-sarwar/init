import SwiftUI

/// What a Wrapped card says. Plain values: the caller decides what is true and what may be shown,
/// and the design system draws exactly this and nothing else.
public struct WrappedCardContent: Sendable, Hashable {
    public enum Layout: String, Sendable, Hashable, CaseIterable {
        case weekly
        case monthly
        case yearly
        case circle
    }

    public struct Stat: Sendable, Hashable, Identifiable {
        public let id: String
        public let value: String
        public let label: String
        public let symbolName: String

        public init(id: String, value: String, label: String, symbolName: String) {
            self.id = id
            self.value = value
            self.label = label
            self.symbolName = symbolName
        }
    }

    public struct Badge: Sendable, Hashable, Identifiable {
        public let id: String
        public let title: String
        public let artworkID: String
        public let rarity: BadgeRarity

        public init(id: String, title: String, artworkID: String, rarity: BadgeRarity) {
            self.id = id
            self.title = title
            self.artworkID = artworkID
            self.rarity = rarity
        }
    }

    public var layout: Layout
    public var periodLabel: String
    public var headline: String
    public var subhead: String
    public var stats: [Stat]
    public var badges: [Badge]
    /// The sharer's own Milo. Always theirs, never another member's.
    public var style: MiloStyle
    public var pod: PodStyle?
    /// A circle card shows how many others are in the pod as a count, never a face or a name.
    public var others: Int
    public var isQuiet: Bool
    public var footnote: String

    public init(
        layout: Layout,
        periodLabel: String,
        headline: String,
        subhead: String,
        stats: [Stat],
        badges: [Badge] = [],
        style: MiloStyle,
        pod: PodStyle? = nil,
        others: Int = 0,
        isQuiet: Bool = false,
        footnote: String = "We're in it together."
    ) {
        self.layout = layout
        self.periodLabel = periodLabel
        self.headline = headline
        self.subhead = subhead
        self.stats = stats
        self.badges = badges
        self.style = style
        self.pod = pod
        self.others = max(0, others)
        self.isQuiet = isQuiet
        self.footnote = footnote
    }

    /// Everything on the card as a sentence, for people who can't see it.
    public var spokenSummary: String {
        let facts = stats.map { "\($0.value) \($0.label)" } + badges.map(\.title)
        return "\(headline) \(periodLabel). \(facts.isEmpty ? subhead : facts.joined(separator: ", "))"
    }
}

/// A Wrapped as a poster: dark green and cream, pea pods behind, Milo (or the pod) in front, and
/// only the figures the person chose.
///
/// It is artwork with fixed proportions, so sizes scale with the card's width rather than Dynamic
/// Type, and it takes its palette as a value: the exported image is pixel-for-pixel the preview.
public struct WrappedShareCard: View {
    private let content: WrappedCardContent
    private let shape: ShareCardShape
    private let palette: Palette

    public init(content: WrappedCardContent, shape: ShareCardShape, palette: Palette = .podLight) {
        self.content = content
        self.shape = shape
        self.palette = palette
    }

    private var ink: Color {
        palette.navigationContent.color
    }

    private var pop: Color {
        palette.navigationSelected.color
    }

    private var statLimit: Int {
        switch shape {
        case .story: 5
        case .portrait: 4
        case .square: 3
        }
    }

    public var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / 360
            ZStack(alignment: .topLeading) {
                palette.navigation.color
                PeaPodBackdrop(arrangement: backdrop, husk: ink, pea: pop, unit: unit)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                VStack(alignment: .leading, spacing: 12 * unit) {
                    header(unit)
                    if content.isQuiet {
                        quiet(unit)
                    } else {
                        switch content.layout {
                        case .weekly: weekly(unit)
                        case .monthly: monthly(unit)
                        case .yearly: yearly(unit)
                        case .circle: circle(unit)
                        }
                    }
                    Text(content.footnote)
                        .font(.system(size: 14 * unit, weight: .bold, design: .rounded))
                        .foregroundStyle(pop)
                }
                .padding(24 * unit)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .clipped()
        }
        .environment(\.colors, ResolvedColors(palette: palette))
    }

    private var backdrop: PeaPodBackdrop.Arrangement {
        switch content.layout {
        case .weekly: .cascade
        case .monthly: .band
        case .yearly, .circle: .corner
        }
    }

    // MARK: Pieces

    private func header(_ unit: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Wordmark(size: 26 * unit, onDark: true)
            Spacer()
            Text(content.periodLabel.uppercased())
                .font(.system(size: 10 * unit, weight: .bold, design: .rounded))
                .tracking(1.1 * unit)
                .foregroundStyle(ink.opacity(0.8))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func headline(_ unit: CGFloat, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6 * unit) {
            Text(content.headline)
                .font(.system(size: size * unit, weight: .black, design: .rounded))
                .tracking(-0.8 * unit)
                .foregroundStyle(ink)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
            Text(content.subhead)
                .font(.system(size: 13 * unit, weight: .semibold, design: .rounded))
                .foregroundStyle(ink.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func milo(_ unit: CGFloat, size: CGFloat) -> some View {
        MiloAvatarView(
            state: content.isQuiet ? .encouraging : .proud,
            size: size * unit,
            style: content.style,
            animated: false,
            grounded: true
        )
    }

    private func pea(_ stat: WrappedCardContent.Stat, unit: CGFloat, valueSize: CGFloat = 28) -> some View {
        HStack(spacing: 10 * unit) {
            Image(systemName: stat.symbolName)
                .font(.system(size: 15 * unit, weight: .bold))
                .foregroundStyle(palette.navigation.color)
                .frame(width: 34 * unit, height: 34 * unit)
                .background(Circle().fill(pop))
            VStack(alignment: .leading, spacing: 0) {
                Text(stat.value)
                    .font(.system(size: valueSize * unit, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(stat.label)
                    .font(.system(size: 12 * unit, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink.opacity(0.85))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private func badgeRow(_ unit: CGFloat, size: CGFloat, limit: Int = 3) -> some View {
        HStack(alignment: .top, spacing: 12 * unit) {
            ForEach(content.badges.prefix(limit)) { badge in
                VStack(spacing: 4 * unit) {
                    AchievementBadgeView(artworkID: badge.artworkID, rarity: badge.rarity, state: .earned, size: size * unit)
                    Text(badge.title)
                        .font(.system(size: 10 * unit, weight: .bold, design: .rounded))
                        .foregroundStyle(ink.opacity(0.9))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: (size + 24) * unit)
                }
            }
        }
    }

    // MARK: Layouts

    private func quiet(_ unit: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * unit) {
            headline(unit, size: 38)
            Spacer(minLength: 0)
            milo(unit, size: shape == .story ? 190 : 130).frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
    }

    private func weekly(_ unit: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * unit) {
            headline(unit, size: shape == .square ? 30 : 36)
            ForEach(content.stats.prefix(statLimit)) { pea($0, unit: unit) }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                if shape != .square, !content.badges.isEmpty {
                    badgeRow(unit, size: 58, limit: 2)
                }
                Spacer(minLength: 0)
                milo(unit, size: shape == .story ? 150 : 100)
            }
        }
    }

    private func monthly(_ unit: CGFloat) -> some View {
        let tiles = Array(content.stats.prefix(shape == .story ? 6 : 4))
        return VStack(alignment: .leading, spacing: 12 * unit) {
            headline(unit, size: shape == .square ? 30 : 36)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10 * unit), GridItem(.flexible(), spacing: 10 * unit)], spacing: 10 * unit) {
                ForEach(tiles) { stat in
                    pea(stat, unit: unit, valueSize: 24)
                        .padding(10 * unit)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 18 * unit, style: .continuous).fill(ink.opacity(0.1)))
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                milo(unit, size: shape == .story ? 110 : 80)
                Spacer(minLength: 0)
                if shape != .square {
                    badgeRow(unit, size: 52, limit: 3)
                }
            }
        }
    }

    private func yearly(_ unit: CGFloat) -> some View {
        let hero = content.stats.first
        return VStack(alignment: .leading, spacing: 10 * unit) {
            headline(unit, size: shape == .square ? 28 : 34)
            if let hero {
                Text(hero.value)
                    .font(.system(size: (shape == .square ? 64 : 88) * unit, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(pop)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(hero.label)
                    .font(.system(size: 16 * unit, weight: .bold, design: .rounded))
                    .foregroundStyle(ink)
            }
            HStack(alignment: .top, spacing: 14 * unit) {
                ForEach(content.stats.dropFirst().prefix(shape == .square ? 2 : 3)) { stat in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(stat.value).font(.system(size: 20 * unit, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(ink)
                        Text(stat.label).font(.system(size: 10 * unit, weight: .semibold, design: .rounded))
                            .foregroundStyle(ink.opacity(0.85))
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                if shape != .square {
                    badgeRow(unit, size: 64, limit: 3)
                }
                Spacer(minLength: 0)
                milo(unit, size: shape == .story ? 130 : 90)
            }
        }
    }

    private func circle(_ unit: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * unit) {
            headline(unit, size: shape == .square ? 28 : 34)
            PodView(
                members: [PodMember(id: "you", name: "You", style: content.style, isViewer: true)],
                overflow: content.others,
                style: content.pod ?? .garden,
                animated: false,
                width: 312 * unit,
                maximumPeaSize: 78 * unit
            )
            .frame(maxWidth: .infinity)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10 * unit), GridItem(.flexible(), spacing: 10 * unit)], spacing: 10 * unit) {
                ForEach(content.stats.prefix(shape == .square ? 2 : 4)) { stat in
                    pea(stat, unit: unit, valueSize: 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
        }
    }

    #if canImport(UIKit)
        /// Draws the card at its export size. Returns `nil` if the system can't produce an image.
        @MainActor
        public static func render(content: WrappedCardContent, shape: ShareCardShape, palette: Palette = .podLight) -> UIImage? {
            let points = CGSize(width: 360, height: 360 / shape.aspectRatio)
            let renderer = ImageRenderer(
                content: WrappedShareCard(content: content, shape: shape, palette: palette).frame(
                    width: points.width,
                    height: points.height
                )
            )
            renderer.scale = shape.pixelSize.width / points.width
            return renderer.uiImage
        }
    #endif
}

#if os(iOS)
    #Preview("Wrapped cards") {
        let stats = [
            WrappedCardContent.Stat(id: "a", value: "18", label: "commitments met", symbolName: "checkmark.seal.fill"),
            WrappedCardContent.Stat(id: "b", value: "5 of 6", label: "planned days kept", symbolName: "calendar"),
            WrappedCardContent.Stat(id: "c", value: "2h 10m", label: "of focus time", symbolName: "timer"),
            WrappedCardContent.Stat(id: "d", value: "2", label: "challenges completed", symbolName: "trophy.fill"),
        ]
        let badges = [
            WrappedCardContent.Badge(id: "1", title: "Seven Leaves", artworkID: "seven-leaves", rarity: .uncommon),
            WrappedCardContent.Badge(id: "2", title: "First Seeds", artworkID: "first-seeds", rarity: .rare),
        ]
        return ScrollView(.horizontal) {
            HStack(spacing: Spacing.lg) {
                ForEach(WrappedCardContent.Layout.allCases, id: \.self) { layout in
                    WrappedShareCard(
                        content: WrappedCardContent(
                            layout: layout, periodLabel: "Nov 29 – Dec 5", headline: "Your week, in bloom.",
                            subhead: "Here's what you grew these seven days.", stats: stats, badges: badges,
                            style: MiloStyle(colorID: "peach", accessoryID: "glasses"), others: 3
                        ),
                        shape: .story
                    )
                    .aspectRatio(ShareCardShape.story.aspectRatio, contentMode: .fit)
                    .frame(width: 260)
                }
            }
        }
    }
#endif
