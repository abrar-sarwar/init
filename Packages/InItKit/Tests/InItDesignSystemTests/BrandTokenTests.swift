import Foundation
import InItDesignSystem
import Testing

@Suite("Brand tokens")
struct BrandTokenTests {
    /// Every text/background pairing the components actually use, per palette.
    private func textPairs(_ p: Palette) -> [(String, ColorValue, ColorValue)] {
        [
            ("primary text on background", p.textPrimary, p.background),
            ("primary text on surface", p.textPrimary, p.surface),
            ("primary text on tinted surface", p.textPrimary, p.surfaceTinted),
            ("secondary text on background", p.textSecondary, p.background),
            ("secondary text on surface", p.textSecondary, p.surface),
            ("secondary text on tinted surface", p.textSecondary, p.surfaceTinted),
            ("tertiary text on background", p.textTertiary, p.background),
            ("tertiary text on surface", p.textTertiary, p.surface),
            ("primary button label", p.textOnAccent, p.accent),
            ("pressed primary button label", p.textOnAccent, p.accentStrong),
            ("soft button label", p.accentStrong, p.accentSoft),
            ("outlined button label", p.accentStrong, p.background),
            ("link on surface", p.accentStrong, p.surface),
            ("selected chip label", p.textOnSelected, p.selected),
            ("tab bar label", p.navigationContent, p.navigation),
            ("selected tab label", p.navigationSelectedContent, p.navigationSelected),
            ("success ink on surface", p.success, p.surface),
            ("warning ink on surface", p.warning, p.surface),
            ("danger ink on surface", p.danger, p.surface),
            ("info ink on surface", p.info, p.surface),
            ("success ink on background", p.success, p.background),
            ("danger ink on background", p.danger, p.background),
        ]
    }

    @Test("Text meets WCAG AA (4.5:1) on every surface it is placed on, in every built-in theme")
    func textContrast() {
        for theme in Theme.builtIn {
            for (mode, palette) in [("light", theme.light), ("dark", theme.dark)] {
                for (name, foreground, background) in textPairs(palette) {
                    let ratio = foreground.contrastRatio(with: background)
                    #expect(ratio >= 4.5, "\(theme.id) \(mode): \(name) is \(String(format: "%.2f", ratio)):1")
                }
            }
        }
    }

    @Test("Progress and selection can be told from what is behind them (3:1 for non-text)")
    func nonTextContrast() {
        for theme in Theme.builtIn {
            for (mode, palette) in [("light", theme.light), ("dark", theme.dark)] {
                let progress = palette.progress.contrastRatio(with: palette.progressTrack)
                #expect(progress >= 3, "\(theme.id) \(mode): progress on its track is \(String(format: "%.2f", progress)):1")
                let tab = palette.navigationSelected.contrastRatio(with: palette.navigation)
                #expect(tab >= 3, "\(theme.id) \(mode): selected tab on the bar is \(String(format: "%.2f", tab)):1")
                let disabled = palette.textDisabled.contrastRatio(with: palette.disabled)
                #expect(disabled >= 1.8, "\(theme.id) \(mode): disabled labels stay legible, deliberately quiet")
            }
        }
    }

    @Test("The default theme is the pea-pod brand: cream paper, charcoal text, forest actions, pea selection")
    func brand() {
        let light = Theme.matcha.light
        #expect(light == Palette.podLight)
        #expect(light.background == ColorValue(hex: 0xF7F7E9))
        #expect(light.textPrimary == ColorValue(hex: 0x222622))
        #expect(light.accent == ColorValue(hex: 0x285C35))
        #expect(light.accentStrong == ColorValue(hex: 0x19452A))
        #expect(light.selected == ColorValue(hex: 0xB5D975))
        #expect(light.highlight == ColorValue(hex: 0x70B65B))
        #expect(light.butter == ColorValue(hex: 0xEED575))
        #expect(light.sky == ColorValue(hex: 0xA7D4E9))
        #expect(light.coral == ColorValue(hex: 0xEF8975))
        #expect(light.lavender == ColorValue(hex: 0xC7B7E9))
    }

    @Test("Dark mode is its own design, not an inversion: dark green surfaces, pea-green actions")
    func darkMode() {
        let dark = Theme.matcha.dark
        #expect(dark.background.relativeLuminance < 0.02)
        #expect(dark.surface.green > dark.surface.red, "surfaces lean green, not neutral grey")
        #expect(dark.accent == ColorValue(hex: 0xB5D975), "pea green carries actions on dark")
        #expect(dark.accent != Theme.matcha.light.accent)
    }

    @Test("Contrast maths matches the WCAG reference values")
    func contrastMaths() {
        let black = ColorValue(hex: 0x000000), white = ColorValue(hex: 0xFFFFFF)
        #expect(abs(black.contrastRatio(with: white) - 21) < 0.01)
        #expect(abs(white.contrastRatio(with: white) - 1) < 0.0001)
        #expect(black.contrastRatio(with: white) == white.contrastRatio(with: black))
        #expect(black.mixed(with: white, by: 0.5) == ColorValue(red: 0.5, green: 0.5, blue: 0.5))
    }
}
