import Foundation

/// Additional built-in themes. All meet the same semantic roles; contrast verified by tests.
public extension Palette {
    static let lavenderLight = Palette(
        background: ColorValue(hex: 0xF6F3FA), surface: ColorValue(hex: 0xFFFFFF), surfaceElevated: ColorValue(hex: 0xFFFFFF),
        surfaceTinted: ColorValue(hex: 0xECE6F5),
        textPrimary: ColorValue(hex: 0x2A2340), textSecondary: ColorValue(hex: 0x5B5272), textTertiary: ColorValue(hex: 0x8B829E),
        textOnAccent: ColorValue(hex: 0x1F1830),
        accent: ColorValue(hex: 0xB9A6E3), accentStrong: ColorValue(hex: 0x8A72C9), accentSoft: ColorValue(hex: 0xE3DAF4),
        success: ColorValue(hex: 0x4F9D69), warning: ColorValue(hex: 0xD9A441), danger: ColorValue(hex: 0xC9544F),
        info: ColorValue(hex: 0x5B8DB8),
        border: ColorValue(hex: 0x2A2340, opacity: 0.08), shadow: ColorValue(hex: 0x2A2340, opacity: 0.10)
    )
    static let lavenderDark = Palette(
        background: ColorValue(hex: 0x15121D), surface: ColorValue(hex: 0x201B2B), surfaceElevated: ColorValue(hex: 0x2A2437),
        surfaceTinted: ColorValue(hex: 0x272033),
        textPrimary: ColorValue(hex: 0xF3F0F8), textSecondary: ColorValue(hex: 0xBDB5CC), textTertiary: ColorValue(hex: 0x8C8499),
        textOnAccent: ColorValue(hex: 0x1A1426),
        accent: ColorValue(hex: 0xC4B2EB), accentStrong: ColorValue(hex: 0xA48FDC), accentSoft: ColorValue(hex: 0x3A2F52),
        success: ColorValue(hex: 0x6CC087), warning: ColorValue(hex: 0xE5B65A), danger: ColorValue(hex: 0xE2706B),
        info: ColorValue(hex: 0x7FAEDC),
        border: ColorValue(hex: 0xFFFFFF, opacity: 0.10), shadow: ColorValue(hex: 0x000000, opacity: 0.45)
    )
    static let sunsetLight = Palette(
        background: ColorValue(hex: 0xFBF4EE), surface: ColorValue(hex: 0xFFFFFF), surfaceElevated: ColorValue(hex: 0xFFFFFF),
        surfaceTinted: ColorValue(hex: 0xF7E6DA),
        textPrimary: ColorValue(hex: 0x3A2520), textSecondary: ColorValue(hex: 0x6E524A), textTertiary: ColorValue(hex: 0x9C8378),
        textOnAccent: ColorValue(hex: 0x2E1A14),
        accent: ColorValue(hex: 0xF2B38F), accentStrong: ColorValue(hex: 0xD9805A), accentSoft: ColorValue(hex: 0xF8DCCB),
        success: ColorValue(hex: 0x4F9D69), warning: ColorValue(hex: 0xD9A441), danger: ColorValue(hex: 0xC9544F),
        info: ColorValue(hex: 0x5B8DB8),
        border: ColorValue(hex: 0x3A2520, opacity: 0.08), shadow: ColorValue(hex: 0x3A2520, opacity: 0.10)
    )
    static let sunsetDark = Palette(
        background: ColorValue(hex: 0x1C1412), surface: ColorValue(hex: 0x271D1A), surfaceElevated: ColorValue(hex: 0x322623),
        surfaceTinted: ColorValue(hex: 0x30221E),
        textPrimary: ColorValue(hex: 0xF8F1EC), textSecondary: ColorValue(hex: 0xCDBBB2), textTertiary: ColorValue(hex: 0x9A8880),
        textOnAccent: ColorValue(hex: 0x261712),
        accent: ColorValue(hex: 0xF4BE9F), accentStrong: ColorValue(hex: 0xE2926E), accentSoft: ColorValue(hex: 0x4A3029),
        success: ColorValue(hex: 0x6CC087), warning: ColorValue(hex: 0xE5B65A), danger: ColorValue(hex: 0xE2706B),
        info: ColorValue(hex: 0x7FAEDC),
        border: ColorValue(hex: 0xFFFFFF, opacity: 0.10), shadow: ColorValue(hex: 0x000000, opacity: 0.45)
    )
    static let oceanLight = Palette(
        background: ColorValue(hex: 0xEFF5F7), surface: ColorValue(hex: 0xFFFFFF), surfaceElevated: ColorValue(hex: 0xFFFFFF),
        surfaceTinted: ColorValue(hex: 0xDFECF1),
        textPrimary: ColorValue(hex: 0x15303A), textSecondary: ColorValue(hex: 0x45626C), textTertiary: ColorValue(hex: 0x7A929A),
        textOnAccent: ColorValue(hex: 0x0F2730),
        accent: ColorValue(hex: 0x8FC7D6), accentStrong: ColorValue(hex: 0x4F9BB0), accentSoft: ColorValue(hex: 0xCFE5EC),
        success: ColorValue(hex: 0x4F9D69), warning: ColorValue(hex: 0xD9A441), danger: ColorValue(hex: 0xC9544F),
        info: ColorValue(hex: 0x5B8DB8),
        border: ColorValue(hex: 0x15303A, opacity: 0.08), shadow: ColorValue(hex: 0x15303A, opacity: 0.10)
    )
    static let oceanDark = Palette(
        background: ColorValue(hex: 0x0F181C), surface: ColorValue(hex: 0x172328), surfaceElevated: ColorValue(hex: 0x1F2E34),
        surfaceTinted: ColorValue(hex: 0x1C2C32),
        textPrimary: ColorValue(hex: 0xEEF5F7), textSecondary: ColorValue(hex: 0xB3C6CC), textTertiary: ColorValue(hex: 0x82979E),
        textOnAccent: ColorValue(hex: 0x0D2027),
        accent: ColorValue(hex: 0x9ED3E1), accentStrong: ColorValue(hex: 0x6FB3C6), accentSoft: ColorValue(hex: 0x24404A),
        success: ColorValue(hex: 0x6CC087), warning: ColorValue(hex: 0xE5B65A), danger: ColorValue(hex: 0xE2706B),
        info: ColorValue(hex: 0x7FAEDC),
        border: ColorValue(hex: 0xFFFFFF, opacity: 0.10), shadow: ColorValue(hex: 0x000000, opacity: 0.45)
    )
}

public extension Theme {
    static let lavender = Theme(id: "lavender", name: "Lavender", light: .lavenderLight, dark: .lavenderDark)
    static let sunset = Theme(id: "sunset", name: "Sunset", light: .sunsetLight, dark: .sunsetDark)
    static let ocean = Theme(id: "ocean", name: "Ocean", light: .oceanLight, dark: .oceanDark)
}
