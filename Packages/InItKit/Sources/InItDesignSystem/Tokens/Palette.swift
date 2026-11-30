import Foundation

/// Semantic color roles. Views reference roles, never raw colors, so a theme swap re-skins the app.
public struct Palette: Sendable, Hashable, Codable {
    // Surfaces
    public var background: ColorValue
    public var surface: ColorValue
    public var surfaceElevated: ColorValue
    public var surfaceTinted: ColorValue
    // Content
    public var textPrimary: ColorValue
    public var textSecondary: ColorValue
    public var textTertiary: ColorValue
    public var textOnAccent: ColorValue
    // Brand
    public var accent: ColorValue
    public var accentStrong: ColorValue
    public var accentSoft: ColorValue
    // Status
    public var success: ColorValue
    public var warning: ColorValue
    public var danger: ColorValue
    public var info: ColorValue
    // Lines & shadows
    public var border: ColorValue
    public var shadow: ColorValue

    public init(
        background: ColorValue, surface: ColorValue, surfaceElevated: ColorValue, surfaceTinted: ColorValue,
        textPrimary: ColorValue, textSecondary: ColorValue, textTertiary: ColorValue, textOnAccent: ColorValue,
        accent: ColorValue, accentStrong: ColorValue, accentSoft: ColorValue,
        success: ColorValue, warning: ColorValue, danger: ColorValue, info: ColorValue,
        border: ColorValue, shadow: ColorValue
    ) {
        self.background = background
        self.surface = surface
        self.surfaceElevated = surfaceElevated
        self.surfaceTinted = surfaceTinted
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.textTertiary = textTertiary
        self.textOnAccent = textOnAccent
        self.accent = accent
        self.accentStrong = accentStrong
        self.accentSoft = accentSoft
        self.success = success
        self.warning = warning
        self.danger = danger
        self.info = info
        self.border = border
        self.shadow = shadow
    }
}

// MARK: - Provisional "Matcha" palette (branding not final)

public extension Palette {
    /// Soft matcha green, cream, white, dark forest text.
    static let matchaLight = Palette(
        background: ColorValue(hex: 0xF7F4EA), // cream
        surface: ColorValue(hex: 0xFFFFFF),
        surfaceElevated: ColorValue(hex: 0xFFFFFF),
        surfaceTinted: ColorValue(hex: 0xE9F0DF),
        textPrimary: ColorValue(hex: 0x1F3326), // dark forest
        textSecondary: ColorValue(hex: 0x4F6354),
        textTertiary: ColorValue(hex: 0x7E8F83),
        textOnAccent: ColorValue(hex: 0x14241B),
        accent: ColorValue(hex: 0x9CC49A), // matcha
        accentStrong: ColorValue(hex: 0x6FA06E),
        accentSoft: ColorValue(hex: 0xD6E6D1),
        success: ColorValue(hex: 0x4F9D69),
        warning: ColorValue(hex: 0xD9A441),
        danger: ColorValue(hex: 0xC9544F),
        info: ColorValue(hex: 0x5B8DB8),
        border: ColorValue(hex: 0x1F3326, opacity: 0.08),
        shadow: ColorValue(hex: 0x1F3326, opacity: 0.10)
    )

    static let matchaDark = Palette(
        background: ColorValue(hex: 0x111A14),
        surface: ColorValue(hex: 0x1A261E),
        surfaceElevated: ColorValue(hex: 0x223028),
        surfaceTinted: ColorValue(hex: 0x1F2F24),
        textPrimary: ColorValue(hex: 0xF2F5EE),
        textSecondary: ColorValue(hex: 0xB7C4B9),
        textTertiary: ColorValue(hex: 0x849384),
        textOnAccent: ColorValue(hex: 0x10201A),
        accent: ColorValue(hex: 0xA8D1A4),
        accentStrong: ColorValue(hex: 0x86B985),
        accentSoft: ColorValue(hex: 0x2E4634),
        success: ColorValue(hex: 0x6CC087),
        warning: ColorValue(hex: 0xE5B65A),
        danger: ColorValue(hex: 0xE2706B),
        info: ColorValue(hex: 0x7FAEDC),
        border: ColorValue(hex: 0xFFFFFF, opacity: 0.10),
        shadow: ColorValue(hex: 0x000000, opacity: 0.45)
    )
}
