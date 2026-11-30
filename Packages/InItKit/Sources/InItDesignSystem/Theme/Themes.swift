import Foundation

/// Personal and circle themes. Each fills the same semantic roles as the pea-pod palette: a deep
/// action colour on a soft tinted paper, with a lighter selection colour. Contrast is verified by tests.
public extension Palette {
    static let lavenderLight = Palette(
        background: ColorValue(hex: 0xF6F3FA), backgroundSoft: ColorValue(hex: 0xEFEAF7),
        surface: ColorValue(hex: 0xFFFFFF), surfaceElevated: ColorValue(hex: 0xFFFFFF), surfaceTinted: ColorValue(hex: 0xE7DFF5),
        textPrimary: ColorValue(hex: 0x262038), textSecondary: ColorValue(hex: 0x574F6E), textTertiary: ColorValue(hex: 0x665E7E),
        textOnAccent: ColorValue(hex: 0xF6F3FA),
        accent: ColorValue(hex: 0x4F3D8C), accentStrong: ColorValue(hex: 0x3A2B6E), accentSoft: ColorValue(hex: 0xDDD2F5),
        selected: ColorValue(hex: 0xC9B8F0), textOnSelected: ColorValue(hex: 0x2E2259),
        progress: ColorValue(hex: 0x6E58BF), progressTrack: ColorValue(hex: 0xEAE4F6),
        navigation: ColorValue(hex: 0x2E2259), navigationContent: ColorValue(hex: 0xF6F3FA),
        navigationSelected: ColorValue(hex: 0xC9B8F0), navigationSelectedContent: ColorValue(hex: 0x2E2259),
        disabled: ColorValue(hex: 0xE1DCEB), textDisabled: ColorValue(hex: 0x8F88A3),
        highlight: ColorValue(hex: 0x9A84D6), highlightSoft: ColorValue(hex: 0xD9CEF3),
        expressive: .light, status: .light,
        border: ColorValue(hex: 0x262038, opacity: 0.10), shadow: ColorValue(hex: 0x2E2259, opacity: 0.10)
    )
    static let lavenderDark = Palette(
        background: ColorValue(hex: 0x14111C), backgroundSoft: ColorValue(hex: 0x191524),
        surface: ColorValue(hex: 0x201B2B), surfaceElevated: ColorValue(hex: 0x2A2437), surfaceTinted: ColorValue(hex: 0x2A2240),
        textPrimary: ColorValue(hex: 0xF3F0F8), textSecondary: ColorValue(hex: 0xBDB5CC), textTertiary: ColorValue(hex: 0x9D95AE),
        textOnAccent: ColorValue(hex: 0x1F1638),
        accent: ColorValue(hex: 0xC9B8F0), accentStrong: ColorValue(hex: 0xD7CAF5), accentSoft: ColorValue(hex: 0x3A2F52),
        selected: ColorValue(hex: 0x56449A), textOnSelected: ColorValue(hex: 0xF3F0F8),
        progress: ColorValue(hex: 0xAF9BE6), progressTrack: ColorValue(hex: 0x322A45),
        navigation: ColorValue(hex: 0x2C2540), navigationContent: ColorValue(hex: 0xF3F0F8),
        navigationSelected: ColorValue(hex: 0xC9B8F0), navigationSelectedContent: ColorValue(hex: 0x1F1638),
        disabled: ColorValue(hex: 0x2C2738), textDisabled: ColorValue(hex: 0x7C7590),
        highlight: ColorValue(hex: 0x9A84D6), highlightSoft: ColorValue(hex: 0x3F3366),
        expressive: .dark, status: .dark,
        border: ColorValue(hex: 0xFFFFFF, opacity: 0.10), shadow: ColorValue(hex: 0x000000, opacity: 0.45)
    )
    static let sunsetLight = Palette(
        background: ColorValue(hex: 0xFBF4EE), backgroundSoft: ColorValue(hex: 0xF7ECE3),
        surface: ColorValue(hex: 0xFFFFFF), surfaceElevated: ColorValue(hex: 0xFFFFFF), surfaceTinted: ColorValue(hex: 0xF7E3D5),
        textPrimary: ColorValue(hex: 0x33211C), textSecondary: ColorValue(hex: 0x6B4E45), textTertiary: ColorValue(hex: 0x7A5D53),
        textOnAccent: ColorValue(hex: 0xFBF4EE),
        accent: ColorValue(hex: 0x9A4526), accentStrong: ColorValue(hex: 0x743119), accentSoft: ColorValue(hex: 0xF8DCCB),
        selected: ColorValue(hex: 0xF6BE9C), textOnSelected: ColorValue(hex: 0x5E2712),
        progress: ColorValue(hex: 0xBF5C36), progressTrack: ColorValue(hex: 0xF6E8DD),
        navigation: ColorValue(hex: 0x5E2712), navigationContent: ColorValue(hex: 0xFBF4EE),
        navigationSelected: ColorValue(hex: 0xF6BE9C), navigationSelectedContent: ColorValue(hex: 0x5E2712),
        disabled: ColorValue(hex: 0xEBE0D8), textDisabled: ColorValue(hex: 0xA08F87),
        highlight: ColorValue(hex: 0xE2926E), highlightSoft: ColorValue(hex: 0xF8D5C0),
        expressive: .light, status: .light,
        border: ColorValue(hex: 0x33211C, opacity: 0.10), shadow: ColorValue(hex: 0x5E2712, opacity: 0.10)
    )
    static let sunsetDark = Palette(
        background: ColorValue(hex: 0x1A1210), backgroundSoft: ColorValue(hex: 0x201613),
        surface: ColorValue(hex: 0x271D1A), surfaceElevated: ColorValue(hex: 0x322623), surfaceTinted: ColorValue(hex: 0x3A241B),
        textPrimary: ColorValue(hex: 0xF8F1EC), textSecondary: ColorValue(hex: 0xCDBBB2), textTertiary: ColorValue(hex: 0xAC9A91),
        textOnAccent: ColorValue(hex: 0x2B140B),
        accent: ColorValue(hex: 0xF6BE9C), accentStrong: ColorValue(hex: 0xF8CEB4), accentSoft: ColorValue(hex: 0x4A3029),
        selected: ColorValue(hex: 0x8A4126), textOnSelected: ColorValue(hex: 0xF8F1EC),
        progress: ColorValue(hex: 0xE9A27F), progressTrack: ColorValue(hex: 0x3D2C26),
        navigation: ColorValue(hex: 0x38251F), navigationContent: ColorValue(hex: 0xF8F1EC),
        navigationSelected: ColorValue(hex: 0xF6BE9C), navigationSelectedContent: ColorValue(hex: 0x2B140B),
        disabled: ColorValue(hex: 0x332723), textDisabled: ColorValue(hex: 0x8B7A72),
        highlight: ColorValue(hex: 0xE2926E), highlightSoft: ColorValue(hex: 0x5C3525),
        expressive: .dark, status: .dark,
        border: ColorValue(hex: 0xFFFFFF, opacity: 0.10), shadow: ColorValue(hex: 0x000000, opacity: 0.45)
    )
    static let oceanLight = Palette(
        background: ColorValue(hex: 0xEFF5F7), backgroundSoft: ColorValue(hex: 0xE6F0F3),
        surface: ColorValue(hex: 0xFFFFFF), surfaceElevated: ColorValue(hex: 0xFFFFFF), surfaceTinted: ColorValue(hex: 0xD9E9EE),
        textPrimary: ColorValue(hex: 0x15262C), textSecondary: ColorValue(hex: 0x435C65), textTertiary: ColorValue(hex: 0x536B74),
        textOnAccent: ColorValue(hex: 0xEFF5F7),
        accent: ColorValue(hex: 0x1F5F72), accentStrong: ColorValue(hex: 0x154553), accentSoft: ColorValue(hex: 0xCFE5EC),
        selected: ColorValue(hex: 0xA9D6E3), textOnSelected: ColorValue(hex: 0x0F3541),
        progress: ColorValue(hex: 0x2F7F96), progressTrack: ColorValue(hex: 0xDEEBEF),
        navigation: ColorValue(hex: 0x0F3541), navigationContent: ColorValue(hex: 0xEFF5F7),
        navigationSelected: ColorValue(hex: 0xA9D6E3), navigationSelectedContent: ColorValue(hex: 0x0F3541),
        disabled: ColorValue(hex: 0xD9E2E5), textDisabled: ColorValue(hex: 0x86979D),
        highlight: ColorValue(hex: 0x4F9BB0), highlightSoft: ColorValue(hex: 0xC2E0E9),
        expressive: .light, status: .light,
        border: ColorValue(hex: 0x15262C, opacity: 0.10), shadow: ColorValue(hex: 0x0F3541, opacity: 0.10)
    )
    static let oceanDark = Palette(
        background: ColorValue(hex: 0x0E171A), backgroundSoft: ColorValue(hex: 0x121D21),
        surface: ColorValue(hex: 0x172328), surfaceElevated: ColorValue(hex: 0x1F2E34), surfaceTinted: ColorValue(hex: 0x17323B),
        textPrimary: ColorValue(hex: 0xEEF5F7), textSecondary: ColorValue(hex: 0xB3C6CC), textTertiary: ColorValue(hex: 0x91A7AE),
        textOnAccent: ColorValue(hex: 0x0A2630),
        accent: ColorValue(hex: 0xA9D6E3), accentStrong: ColorValue(hex: 0xC0E2EC), accentSoft: ColorValue(hex: 0x24404A),
        selected: ColorValue(hex: 0x245E70), textOnSelected: ColorValue(hex: 0xEEF5F7),
        progress: ColorValue(hex: 0x7FC0D3), progressTrack: ColorValue(hex: 0x24363C),
        navigation: ColorValue(hex: 0x1D2F36), navigationContent: ColorValue(hex: 0xEEF5F7),
        navigationSelected: ColorValue(hex: 0xA9D6E3), navigationSelectedContent: ColorValue(hex: 0x0A2630),
        disabled: ColorValue(hex: 0x233034), textDisabled: ColorValue(hex: 0x70848B),
        highlight: ColorValue(hex: 0x4F9BB0), highlightSoft: ColorValue(hex: 0x1F4B58),
        expressive: .dark, status: .dark,
        border: ColorValue(hex: 0xFFFFFF, opacity: 0.10), shadow: ColorValue(hex: 0x000000, opacity: 0.45)
    )
}

public extension Theme {
    static let lavender = Theme(id: "lavender", name: "Lavender", light: .lavenderLight, dark: .lavenderDark)
    static let sunset = Theme(id: "sunset", name: "Sunset", light: .sunsetLight, dark: .sunsetDark)
    static let ocean = Theme(id: "ocean", name: "Ocean", light: .oceanLight, dark: .oceanDark)
}
