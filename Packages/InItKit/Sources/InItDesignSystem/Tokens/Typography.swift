import SwiftUI

/// Type ramp built on system text styles so Dynamic Type works everywhere for free.
/// Rounded design gives the friendly, consumer-social feel; swap `design` in one place to rebrand.
public enum Typography {
    static let design: Font.Design = .rounded

    public static let display = Font.system(.largeTitle, design: design, weight: .bold)
    public static let title = Font.system(.title, design: design, weight: .bold)
    public static let title2 = Font.system(.title2, design: design, weight: .semibold)
    public static let headline = Font.system(.headline, design: design, weight: .semibold)
    public static let body = Font.system(.body, design: design)
    public static let bodyEmphasis = Font.system(.body, design: design, weight: .medium)
    public static let callout = Font.system(.callout, design: design)
    public static let subheadline = Font.system(.subheadline, design: design)
    public static let footnote = Font.system(.footnote, design: design)
    public static let caption = Font.system(.caption, design: design, weight: .medium)
    public static let label = Font.system(.caption2, design: design, weight: .semibold)
    /// Big numbers (progress, streaks).
    public static let numeral = Font.system(.title, design: design, weight: .heavy).monospacedDigit()
}
