import Foundation

/// Semantic color roles. Views reference roles, never raw colors, so a theme swap re-skins the app.
///
/// Roles are grouped by what they are for, not by hue:
/// - surfaces: where content sits
/// - content: text and icons
/// - action: buttons and links
/// - selection, progress, navigation, disabled: states of controls
/// - illustration: Milo's world (highlights and the four expressive accents)
/// - status: success, warning, danger, info
public struct Palette: Sendable, Hashable, Codable {
    /// Surfaces
    public var background: ColorValue
    /// A quieter second background for grouped areas.
    public var backgroundSoft: ColorValue
    public var surface: ColorValue
    public var surfaceElevated: ColorValue
    public var surfaceTinted: ColorValue
    // Content
    public var textPrimary: ColorValue
    public var textSecondary: ColorValue
    public var textTertiary: ColorValue
    public var textOnAccent: ColorValue
    // Action
    /// Primary action fill. Pair with `textOnAccent`.
    public var accent: ColorValue
    /// Secondary action ink: links, icons, outlined and soft buttons.
    public var accentStrong: ColorValue
    /// Soft action fill. Pair with `accentStrong`.
    public var accentSoft: ColorValue
    // Selection
    public var selected: ColorValue
    public var textOnSelected: ColorValue
    // Progress
    public var progress: ColorValue
    public var progressTrack: ColorValue
    // Navigation
    public var navigation: ColorValue
    public var navigationContent: ColorValue
    public var navigationSelected: ColorValue
    public var navigationSelectedContent: ColorValue
    // Disabled
    public var disabled: ColorValue
    public var textDisabled: ColorValue
    // Illustration
    public var highlight: ColorValue
    public var highlightSoft: ColorValue
    public var butter: ColorValue
    public var sky: ColorValue
    public var coral: ColorValue
    public var lavender: ColorValue
    // Status
    public var success: ColorValue
    public var warning: ColorValue
    public var danger: ColorValue
    public var info: ColorValue
    // Lines & shadows
    public var border: ColorValue
    public var shadow: ColorValue

    public init(
        background: ColorValue, backgroundSoft: ColorValue, surface: ColorValue, surfaceElevated: ColorValue, surfaceTinted: ColorValue,
        textPrimary: ColorValue, textSecondary: ColorValue, textTertiary: ColorValue, textOnAccent: ColorValue,
        accent: ColorValue, accentStrong: ColorValue, accentSoft: ColorValue,
        selected: ColorValue, textOnSelected: ColorValue,
        progress: ColorValue, progressTrack: ColorValue,
        navigation: ColorValue, navigationContent: ColorValue, navigationSelected: ColorValue, navigationSelectedContent: ColorValue,
        disabled: ColorValue, textDisabled: ColorValue,
        highlight: ColorValue, highlightSoft: ColorValue,
        expressive: Expressive,
        status: Status,
        border: ColorValue, shadow: ColorValue
    ) {
        self.background = background
        self.backgroundSoft = backgroundSoft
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
        self.selected = selected
        self.textOnSelected = textOnSelected
        self.progress = progress
        self.progressTrack = progressTrack
        self.navigation = navigation
        self.navigationContent = navigationContent
        self.navigationSelected = navigationSelected
        self.navigationSelectedContent = navigationSelectedContent
        self.disabled = disabled
        self.textDisabled = textDisabled
        self.highlight = highlight
        self.highlightSoft = highlightSoft
        butter = expressive.butter
        sky = expressive.sky
        coral = expressive.coral
        lavender = expressive.lavender
        success = status.success
        warning = status.warning
        danger = status.danger
        info = status.info
        self.border = border
        self.shadow = shadow
    }

    /// The four expressive accents. Used sparingly, mostly in illustration.
    public struct Expressive: Sendable, Hashable {
        public var butter: ColorValue
        public var sky: ColorValue
        public var coral: ColorValue
        public var lavender: ColorValue

        public static let light = Expressive(
            butter: ColorValue(hex: 0xEED575),
            sky: ColorValue(hex: 0xA7D4E9),
            coral: ColorValue(hex: 0xEF8975),
            lavender: ColorValue(hex: 0xC7B7E9)
        )

        public static let dark = Expressive(
            butter: ColorValue(hex: 0xE3C95F),
            sky: ColorValue(hex: 0x8FC3DC),
            coral: ColorValue(hex: 0xE88470),
            lavender: ColorValue(hex: 0xB6A4E0)
        )
    }

    /// Status inks. Dark enough to be read as text on light surfaces, light enough on dark ones.
    public struct Status: Sendable, Hashable {
        public var success: ColorValue
        public var warning: ColorValue
        public var danger: ColorValue
        public var info: ColorValue

        public static let light = Status(
            success: ColorValue(hex: 0x2F7D45),
            warning: ColorValue(hex: 0x8A6100),
            danger: ColorValue(hex: 0xB93F35),
            info: ColorValue(hex: 0x2B6A8E)
        )

        public static let dark = Status(
            success: ColorValue(hex: 0x7BCB8C),
            warning: ColorValue(hex: 0xE5B65A),
            danger: ColorValue(hex: 0xEE8679),
            info: ColorValue(hex: 0x8DC0E0)
        )
    }
}

// MARK: - Pea pod: the InIt brand palette

public extension Palette {
    /// Warm cream surfaces, charcoal text, forest-green actions, pea-green selection.
    static let podLight = Palette(
        background: ColorValue(hex: 0xF7F7E9), // warm cream
        backgroundSoft: ColorValue(hex: 0xF1F3E2), // soft cream
        surface: ColorValue(hex: 0xFFFFFF),
        surfaceElevated: ColorValue(hex: 0xFFFFFF),
        surfaceTinted: ColorValue(hex: 0xE4EBCD), // sage
        textPrimary: ColorValue(hex: 0x222622), // charcoal
        textSecondary: ColorValue(hex: 0x566152),
        textTertiary: ColorValue(hex: 0x636D5F),
        textOnAccent: ColorValue(hex: 0xF7F7E9),
        accent: ColorValue(hex: 0x285C35), // forest green
        accentStrong: ColorValue(hex: 0x19452A), // deep green
        accentSoft: ColorValue(hex: 0xD2E9A4), // light pea
        selected: ColorValue(hex: 0xB5D975), // pea green
        textOnSelected: ColorValue(hex: 0x19452A),
        progress: ColorValue(hex: 0x478F38),
        progressTrack: ColorValue(hex: 0xE9EDD8),
        navigation: ColorValue(hex: 0x19452A),
        navigationContent: ColorValue(hex: 0xF7F7E9),
        navigationSelected: ColorValue(hex: 0xB5D975),
        navigationSelectedContent: ColorValue(hex: 0x19452A),
        disabled: ColorValue(hex: 0xDFE3D2),
        textDisabled: ColorValue(hex: 0x8A9285),
        highlight: ColorValue(hex: 0x70B65B), // fresh green
        highlightSoft: ColorValue(hex: 0xC6E3BD), // mint
        expressive: .light,
        status: .light,
        border: ColorValue(hex: 0x222622, opacity: 0.10),
        shadow: ColorValue(hex: 0x19452A, opacity: 0.10)
    )

    /// Deep green and charcoal, not an inverted light mode: pea green becomes the action colour.
    static let podDark = Palette(
        background: ColorValue(hex: 0x101612),
        backgroundSoft: ColorValue(hex: 0x141C16),
        surface: ColorValue(hex: 0x1A241D),
        surfaceElevated: ColorValue(hex: 0x223026),
        surfaceTinted: ColorValue(hex: 0x1F3324),
        textPrimary: ColorValue(hex: 0xF1F4E4),
        textSecondary: ColorValue(hex: 0xB9C4AE),
        textTertiary: ColorValue(hex: 0x98A58F),
        textOnAccent: ColorValue(hex: 0x14301D),
        accent: ColorValue(hex: 0xB5D975),
        accentStrong: ColorValue(hex: 0xC8E694),
        accentSoft: ColorValue(hex: 0x2A4530),
        selected: ColorValue(hex: 0x3A6B45),
        textOnSelected: ColorValue(hex: 0xF1F4E4),
        progress: ColorValue(hex: 0x8FCF68),
        progressTrack: ColorValue(hex: 0x2B3A2E),
        navigation: ColorValue(hex: 0x26352A),
        navigationContent: ColorValue(hex: 0xF1F4E4),
        navigationSelected: ColorValue(hex: 0xB5D975),
        navigationSelectedContent: ColorValue(hex: 0x14301D),
        disabled: ColorValue(hex: 0x2A342C),
        textDisabled: ColorValue(hex: 0x7A8676),
        highlight: ColorValue(hex: 0x70B65B),
        highlightSoft: ColorValue(hex: 0x2F5238),
        expressive: .dark,
        status: .dark,
        border: ColorValue(hex: 0xFFFFFF, opacity: 0.10),
        shadow: ColorValue(hex: 0x000000, opacity: 0.45)
    )

    /// The default theme kept its `matcha` id when the brand moved to the pea-pod palette.
    static let matchaLight = podLight
    static let matchaDark = podDark
}
