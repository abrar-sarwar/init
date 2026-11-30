import SwiftUI

/// Type ramp built on system text styles so Dynamic Type works everywhere for free.
///
/// Headlines are heavy and rounded: confident, editorial, a little soft. Body text is the same
/// family at a comfortable weight. Milo speaks in a hand-drawn face that ships with the system;
/// it is reserved for short lines (speech bubbles, celebrations, share cards), never for
/// paragraphs or controls. No font files are bundled.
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
    public static let caption = Font.system(.caption, design: design, weight: .medium)
    public static let label = Font.system(.caption2, design: design, weight: .bold)
    /// Big numbers (progress, streaks).
    public static let numeral = Font.system(.title, design: design, weight: .heavy).monospacedDigit()
    /// Small numbers in rows and chips.
    public static let numeralSmall = Font.system(.subheadline, design: design, weight: .heavy).monospacedDigit()

    // MARK: Milo's voice

    /// The hand-drawn face: Chalkboard SE Bold. Ships with iOS and macOS, so nothing is bundled or
    /// licensed separately; falls back to the system font if absent. Chosen for open, upright
    /// letterforms that stay legible at bubble size. Changing Milo's voice is this one line.
    static let scriptFace = "ChalkboardSE-Bold"

    /// Speech bubbles.
    public static let script = Font.custom(scriptFace, size: 18, relativeTo: .body)
    /// Celebration lines and share-card accents.
    public static let scriptLarge = Font.custom(scriptFace, size: 26, relativeTo: .title2)
    /// Tiny handwritten notes beside illustrations.
    public static let scriptSmall = Font.custom(scriptFace, size: 14, relativeTo: .footnote)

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
