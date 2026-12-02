import SwiftUI

/// The shape a share card is exported in.
public enum ShareCardShape: String, CaseIterable, Identifiable, Sendable {
    case story
    case square
    case portrait

    public var id: String {
        rawValue
    }

    /// "9:16", "1:1", "4:5".
    public var ratioLabel: String {
        switch self {
        case .story: "9:16"
        case .square: "1:1"
        case .portrait: "4:5"
        }
    }

    public var name: String {
        switch self {
        case .story: "Story"
        case .square: "Square"
        case .portrait: "Portrait"
        }
    }

    /// Width divided by height.
    public var aspectRatio: CGFloat {
        switch self {
        case .story: 9.0 / 16.0
        case .square: 1
        case .portrait: 4.0 / 5.0
        }
    }

    /// Exported pixel size.
    public var pixelSize: CGSize {
        switch self {
        case .story: CGSize(width: 1080, height: 1920)
        case .square: CGSize(width: 1080, height: 1080)
        case .portrait: CGSize(width: 1080, height: 1350)
        }
    }
}

/// What a share card says. Plain values: the caller decides what is true and what may be shown.
public struct ShareCardContent: Sendable, Hashable {
    public struct Fact: Sendable, Hashable, Identifiable {
        public let value: String
        public let label: String
        public var id: String {
            label
        }

        public init(value: String, label: String) {
            self.value = value
            self.label = label
        }
    }

    public var eyebrow: String
    public var headline: String
    public var facts: [Fact]
    public var footnote: String
    /// The Milo on the card. Always the sharer's own.
    public var style: MiloStyle
    /// Set for a circle's card: the pod's colours.
    public var pod: PodStyle?
    /// For a circle's card: how many other members there are. They appear as a count, never a face.
    public var others: Int
    /// Nothing has been recorded yet. The card says so instead of dressing it up.
    public var isEmpty: Bool

    public init(
        eyebrow: String,
        headline: String,
        facts: [Fact],
        footnote: String,
        style: MiloStyle,
        pod: PodStyle? = nil,
        others: Int = 0,
        isEmpty: Bool = false
    ) {
        self.eyebrow = eyebrow
        self.headline = headline
        self.facts = facts
        self.footnote = footnote
        self.style = style
        self.pod = pod
        self.others = max(0, others)
        self.isEmpty = isEmpty
    }
}

/// A recap drawn as a poster: wordmark, a heavy headline, Milo (or a pod), the facts, a sign-off.
///
/// It is artwork with fixed proportions, so sizes scale with the card's width rather than with
/// Dynamic Type, and it takes its palette as a value instead of from the environment: the image
/// exported from it is pixel-for-pixel what was previewed.
public struct ShareCard: View {
    private let content: ShareCardContent
    private let shape: ShareCardShape
    private let palette: Palette
    private let badge: AnyView?

    /// `badge` is a small picture drawn beside the eyebrow, e.g. a circle's own picture.
    public init(content: ShareCardContent, shape: ShareCardShape, palette: Palette = .podLight, badge: AnyView? = nil) {
        self.content = content
        self.shape = shape
        self.palette = palette
        self.badge = badge
    }

    private var ink: Color {
        palette.navigationContent.color
    }

    private var pop: Color {
        palette.navigationSelected.color
    }

    public var body: some View {
        GeometryReader { proxy in
            // Everything is drawn in units of a 360-point-wide card.
            let unit = proxy.size.width / 360
            let compact = shape == .square
            VStack(alignment: .leading, spacing: 14 * unit) {
                HStack(alignment: .firstTextBaseline) {
                    Wordmark(size: 26 * unit, onDark: true)
                    Spacer()
                    if let badge {
                        badge.frame(width: 24 * unit, height: 24 * unit)
                    }
                    Text(content.eyebrow.uppercased())
                        .font(.system(size: 10 * unit, weight: .bold, design: .rounded))
                        .tracking(1.1 * unit)
                        .foregroundStyle(ink.opacity(0.78))
                        .lineLimit(1)
                }
                Text(content.headline)
                    .font(.system(size: (compact ? 32 : 38) * unit, weight: .black, design: .rounded))
                    .tracking(-0.8 * unit)
                    .foregroundStyle(ink)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                if compact {
                    HStack(alignment: .bottom, spacing: 12 * unit) {
                        facts(unit: unit, limit: 3)
                        Spacer(minLength: 0)
                        character(unit: unit, size: 92)
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                } else {
                    character(unit: unit, size: shape == .story ? 150 : 118)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    facts(unit: unit, limit: shape == .story ? 5 : 4)
                }
                Text(content.footnote)
                    .font(Typography.tagline(fixedSize: 16 * unit))
                    .foregroundStyle(pop)
            }
            .padding(24 * unit)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .background(palette.navigation.color)
        }
        .environment(\.colors, ResolvedColors(palette: palette))
    }

    @ViewBuilder
    private func character(unit: CGFloat, size: CGFloat) -> some View {
        if let pod = content.pod {
            PodView(
                members: [PodMember(id: "you", name: "You", style: content.style, isViewer: true)],
                overflow: content.others,
                style: pod,
                animated: false,
                width: size * unit * 2.3,
                maximumPeaSize: size * unit * 0.8
            )
        } else {
            MiloAvatarView(
                state: content.isEmpty ? .encouraging : .proud,
                size: size * unit,
                style: content.style,
                animated: false,
                grounded: true
            )
        }
    }

    private func facts(unit: CGFloat, limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 8 * unit) {
            if content.facts.isEmpty {
                Text("The first step is still ahead.")
                    .font(.system(size: 15 * unit, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink.opacity(0.85))
            }
            ForEach(content.facts.prefix(limit)) { fact in
                HStack(alignment: .firstTextBaseline, spacing: 8 * unit) {
                    Text(fact.value)
                        .font(.system(size: 26 * unit, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(pop)
                    Text(fact.label)
                        .font(.system(size: 14 * unit, weight: .semibold, design: .rounded))
                        .foregroundStyle(ink.opacity(0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }

    /// A sentence with everything on the card, for people who can't see it.
    public static func spokenSummary(_ content: ShareCardContent) -> String {
        let facts = content.facts.map { "\($0.value) \($0.label)" }.joined(separator: ", ")
        return "\(content.headline) \(facts.isEmpty ? "Nothing recorded yet." : facts)"
    }

    #if canImport(UIKit)
        /// Draws the card at its export size. Returns `nil` if the system can't produce an image.
        @MainActor
        public static func render(
            content: ShareCardContent,
            shape: ShareCardShape,
            palette: Palette = .podLight,
            badge: AnyView? = nil
        ) -> UIImage? {
            let points = CGSize(width: 360, height: 360 / shape.aspectRatio)
            let renderer = ImageRenderer(
                content: ShareCard(content: content, shape: shape, palette: palette, badge: badge).frame(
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
    #Preview("Share cards") {
        let content = ShareCardContent(
            eyebrow: "Since November 2",
            headline: "You kept showing up.",
            facts: [
                .init(value: "42", label: "check-ins"),
                .init(value: "18", label: "days you showed up"),
                .init(value: "6", label: "in a row, and counting")
            ],
            footnote: "Small steps. Real growth.",
            style: MiloStyle(colorID: "peach", accessoryID: "glasses")
        )
        return ScrollView {
            VStack(spacing: Spacing.lg) {
                ForEach(ShareCardShape.allCases) { shape in
                    ShareCard(content: content, shape: shape).aspectRatio(shape.aspectRatio, contentMode: .fit).frame(width: 260)
                }
            }
        }
    }
#endif
