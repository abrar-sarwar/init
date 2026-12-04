import SwiftUI

/// The one registry of InIt's interface icons. Every icon the app draws on its own behalf (not a
/// person's words) is an SF Symbol named here, or a domain type's `symbolName` from `InItCore`
/// drawn through `InItSymbol`, so a feature never keeps its own table of glyphs.
///
/// Emoji are not interface icons. They render differently on every OS version, ignore the theme,
/// and read as clip art next to Milo. People can still type emoji in what they write: messages,
/// names, captions and goal titles are theirs and are never filtered.
public enum InItIcon: String, CaseIterable, Sendable {
    // MARK: Challenges

    /// A challenge with nothing more specific to show.
    case challenge
    /// A community or sponsored challenge in Explore.
    case communityChallenge

    // MARK: Reactions (circle activity and chat messages)

    case reactionCheer
    case reactionHeart
    case reactionFire
    case reactionClap
    case reactionStrong
    case reactionLaugh
    case reactionPraise

    // MARK: Milo's flourishes

    case musicNote
    case musicNotes

    // MARK: Sample clips (development reels)

    case guitar
    case celebration
    case laptop
    case timer
    case launch
    case books
    case night
    case running
    case sunrise
    case pencil
    case palette
    case film
    case sprout

    /// The SF Symbol drawn for this icon. Every name here exists on iOS 18.
    public var systemName: String {
        switch self {
        case .challenge: "flag.checkered"
        case .communityChallenge: "flag.2.crossed.fill"
        case .reactionCheer: "party.popper.fill"
        case .reactionHeart: "heart.fill"
        case .reactionFire: "flame.fill"
        case .reactionClap: "hands.clap.fill"
        case .reactionStrong: "dumbbell.fill"
        case .reactionLaugh: "face.smiling.inverse"
        case .reactionPraise: "hands.sparkles.fill"
        case .musicNote: "music.note"
        case .musicNotes: "music.quarternote.3"
        case .guitar: "guitars.fill"
        case .celebration: "party.popper.fill"
        case .laptop: "laptopcomputer"
        case .timer: "timer"
        case .launch: "paperplane.fill"
        case .books: "books.vertical.fill"
        case .night: "moon.stars.fill"
        case .running: "figure.run"
        case .sunrise: "sun.horizon.fill"
        case .pencil: "pencil"
        case .palette: "paintpalette.fill"
        case .film: "film.fill"
        case .sprout: "leaf.fill"
        }
    }
}

/// One way to draw an interface symbol: the rounded type ramp sets its size, a single semibold
/// weight keeps strokes even from screen to screen, and the theme sets its colour. Decorative by
/// default; pass a label when the symbol is the only thing that says what a control does.
public struct InItSymbol: View {
    /// Sizes follow the type ramp, so symbols scale with Dynamic Type next to their text.
    public enum Scale: Sendable, Hashable {
        /// Inside a line of text, a chip or a small button.
        case inline
        /// The leading glyph of a list row or a compact card.
        case row
        /// The lead glyph of a card or a section.
        case title
        /// The single large glyph at the top of a detail screen.
        case hero
        /// A glyph inside a drawn shape that sets its own size (`IconBadge`), in points.
        case fixed(CGFloat)

        var font: Font {
            switch self {
            case .inline: Typography.bodyEmphasis
            case .row: Typography.title3
            case .title: Typography.title
            case .hero: Typography.display
            case let .fixed(size): Font.system(size: size, design: Typography.design)
            }
        }
    }

    /// The one stroke weight for interface symbols, whatever their size.
    public static let weight: Font.Weight = .semibold

    /// Which theme colour the symbol takes.
    public enum Tone: Sendable, CaseIterable {
        /// The brand's deep green.
        case accent
        /// The same ink as body text.
        case primary
        /// Whatever the surrounding view sets (a selected chip, a button label).
        case inherited
    }

    private let systemName: String
    private let scale: Scale
    private let tone: Tone
    private let label: String?
    @Environment(\.colors) private var colors

    /// A registered icon.
    public init(_ icon: InItIcon, scale: Scale = .inline, tone: Tone = .accent, label: String? = nil) {
        self.init(systemName: icon.systemName, scale: scale, tone: tone, label: label)
    }

    /// A domain type's own symbol (`GoalCategory.symbolName`, `Challenge.symbolName`, ...).
    public init(systemName: String, scale: Scale = .inline, tone: Tone = .accent, label: String? = nil) {
        self.systemName = systemName
        self.scale = scale
        self.tone = tone
        self.label = label
    }

    public var body: some View {
        let image = Image(systemName: systemName)
            .font(scale.font)
            .fontWeight(Self.weight)
            .symbolRenderingMode(.hierarchical)
        Group {
            switch tone {
            case .accent: image.foregroundStyle(colors.accentStrong)
            case .primary: image.foregroundStyle(colors.textPrimary)
            case .inherited: image
            }
        }
        .accessibilityLabel(label ?? "")
        .accessibilityHidden(label == nil)
    }
}

public extension IconBadge {
    /// A registered icon on the soft pea-shaped ground.
    init(icon: InItIcon, tint: BadgeTint = .green, size: CGFloat = Size.iconBadge, isSelected: Bool = false) {
        self.init(systemImage: icon.systemName, tint: tint, size: size, isSelected: isSelected)
    }
}

#if os(iOS)
    #Preview("Icon registry") {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 56))], spacing: Spacing.md) {
                ForEach(InItIcon.allCases, id: \.self) { InItSymbol($0, scale: .title) }
            }
            .padding()
        }
        .theme(.matcha)
    }
#endif
