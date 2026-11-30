import SwiftUI

/// A platform-independent, Codable color. Themes are pure data so they can be persisted,
/// synced and eventually edited by users without touching any view.
public struct ColorValue: Sendable, Hashable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var opacity: Double

    public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.opacity = opacity
    }

    /// `0xRRGGBB`
    public init(hex: UInt32, opacity: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }

    public var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }

    public func withOpacity(_ value: Double) -> ColorValue {
        var copy = self
        copy.opacity = value
        return copy
    }
}

// MARK: - Contrast

public extension ColorValue {
    /// WCAG 2 relative luminance of the opaque colour (opacity is ignored).
    var relativeLuminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2 contrast ratio between two opaque colours, from 1 (identical) to 21 (black on white).
    func contrastRatio(with other: ColorValue) -> Double {
        let lighter = max(relativeLuminance, other.relativeLuminance)
        let darker = min(relativeLuminance, other.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// A flat mix toward another colour: `0` is this colour, `1` is the other.
    func mixed(with other: ColorValue, by amount: Double) -> ColorValue {
        let t = min(max(amount, 0), 1)
        return ColorValue(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            opacity: opacity + (other.opacity - opacity) * t
        )
    }
}
