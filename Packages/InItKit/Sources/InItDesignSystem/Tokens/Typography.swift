import SwiftUI

/// Type ramp built on system text styles so Dynamic Type works everywhere for free.
///
/// Headlines are heavy and rounded: confident, editorial, a little soft. Body text is the same
/// family at a comfortable weight. Milo speaks in that family too, a step heavier than body text,
/// so his lines read as part of the app rather than as a novelty face. No font files are bundled.
public enum Typography {
    static let design: Font.Design = .rounded

    /// Hero headlines at the large-title size. `HeroTitle` renders the bigger, scaled version.
    public static let hero = Font.system(.largeTitle, design: design, weight: .black).leading(.tight)

    /// A hero headline at an explicit size. Pass a `@ScaledMetric` value so it follows Dynamic Type.
    public static func hero(size: CGFloat) -> Font {
        Font.system(size: size, weight: .black, design: design).leading(.tight)
    }

    public static let display = Font.system(.largeTitle, design: design, weight: .black)
    public static let title = Font.system(.title, design: design, weight: .heavy)
    public static let title2 = Font.system(.title2, design: design, weight: .bold)
    public static let title3 = Font.system(.title3, design: design, weight: .bold)
    public static let headline = Font.system(.headline, design: design, weight: .bold)
    public static let body = Font.system(.body, design: design)
    public static let bodyEmphasis = Font.system(.body, design: design, weight: .semibold)
    public static let callout = Font.system(.callout, design: design)
    public static let subheadline = Font.system(.subheadline, design: design)
    public static let footnote = Font.system(.footnote, design: design)
    /// A small bold glyph or label that has to hold its own on a photo or a dimmed screen.
    public static let footnoteStrong = Font.system(.footnote, design: design, weight: .bold)
    public static let caption = Font.system(.caption, design: design, weight: .medium)
    public static let label = Font.system(.caption2, design: design, weight: .bold)
    /// Big numbers (progress, streaks).
    public static let numeral = Font.system(.title, design: design, weight: .heavy).monospacedDigit()
    /// Small numbers in rows and chips.
    public static let numeralSmall = Font.system(.subheadline, design: design, weight: .heavy).monospacedDigit()

    /// The brand's own line or a small label drawn at an exact size on a canvas that scales (share cards, a tag over a
    /// figure). Not Milo's voice: that is only `script`, and only for what he says.
    public static func tagline(fixedSize: CGFloat) -> Font {
        Font.system(size: fixedSize, weight: .bold, design: design)
    }

    // MARK: Milo's voice

    /// Milo's lines are set in Chalkboard SE Bold, the face of his character design. It is used for
    /// his speech only: questions, answers, buttons and navigation stay in the system face. The
    /// custom sizes track Dynamic Type through `relativeTo`. Changing his voice is this one place.
    static let scriptFace = "ChalkboardSE-Bold"

    /// Speech bubbles.
    public static let script = Font.custom(scriptFace, size: 17, relativeTo: .body)
    /// Celebration lines and share-card accents.
    public static let scriptLarge = Font.custom(scriptFace, size: 22, relativeTo: .title2)
    /// Small notes beside illustrations.
    /// Big handwriting, for a name written on a name tag.
    public static let scriptDisplay = Font.custom(scriptFace, size: 34, relativeTo: .largeTitle)
    public static let scriptSmall = Font.custom(scriptFace, size: 13, relativeTo: .footnote)

    /// Milo's voice at an exact size, for drawings that scale with their canvas (share cards, signs he holds).
    public static func script(fixedSize: CGFloat) -> Font {
        Font.custom(scriptFace, fixedSize: fixedSize)
    }

    // MARK: Tracking

    /// Tight tracking for `hero` and `display` so heavy headlines sit compactly.
    public static let tightTracking: CGFloat = -0.8
    /// Open tracking for uppercase eyebrow labels.
    public static let eyebrowTracking: CGFloat = 1.1
}

public extension Text {
    /// A heavy, compact headline.
    func heroStyle() -> Text {
        font(Typography.hero).tracking(Typography.tightTracking)
    }

    /// A small uppercase label that sits above a headline.
    func eyebrowStyle() -> Text {
        font(Typography.label).tracking(Typography.eyebrowTracking)
    }
}
