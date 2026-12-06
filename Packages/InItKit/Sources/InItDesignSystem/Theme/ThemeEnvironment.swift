import SwiftUI

/// The resolved colors for the current appearance. Views read `@Environment(\.colors)`.
///
/// One pointer to a shared, immutable palette: `@Environment` stores its value inside every view that reads it, and a
/// 1 KB palette in each view helped overflow the iPhone's main-thread stack during SwiftUI updates.
public struct ResolvedColors: Sendable, Hashable {
    private final class Storage: Sendable {
        let palette: Palette
        init(_ palette: Palette) {
            self.palette = palette
        }
    }

    private let storage: Storage

    public var palette: Palette {
        storage.palette
    }

    public init(palette: Palette) {
        storage = Storage(palette)
    }

    public static func == (lhs: ResolvedColors, rhs: ResolvedColors) -> Bool {
        lhs.storage === rhs.storage || lhs.palette == rhs.palette
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(palette)
    }

    public var background: Color {
        palette.background.color
    }

    public var surface: Color {
        palette.surface.color
    }

    public var surfaceElevated: Color {
        palette.surfaceElevated.color
    }

    public var surfaceTinted: Color {
        palette.surfaceTinted.color
    }

    public var textPrimary: Color {
        palette.textPrimary.color
    }

    public var textSecondary: Color {
        palette.textSecondary.color
    }

    public var textTertiary: Color {
        palette.textTertiary.color
    }

    public var textOnAccent: Color {
        palette.textOnAccent.color
    }

    public var accent: Color {
        palette.accent.color
    }

    public var accentStrong: Color {
        palette.accentStrong.color
    }

    public var accentSoft: Color {
        palette.accentSoft.color
    }

    public var success: Color {
        palette.success.color
    }

    public var warning: Color {
        palette.warning.color
    }

    public var danger: Color {
        palette.danger.color
    }

    public var info: Color {
        palette.info.color
    }

    public var border: Color {
        palette.border.color
    }

    public var shadow: Color {
        palette.shadow.color
    }

    public var backgroundSoft: Color {
        palette.backgroundSoft.color
    }

    public var selected: Color {
        palette.selected.color
    }

    public var textOnSelected: Color {
        palette.textOnSelected.color
    }

    public var progress: Color {
        palette.progress.color
    }

    public var progressTrack: Color {
        palette.progressTrack.color
    }

    public var navigation: Color {
        palette.navigation.color
    }

    public var navigationContent: Color {
        palette.navigationContent.color
    }

    public var navigationSelected: Color {
        palette.navigationSelected.color
    }

    public var navigationSelectedContent: Color {
        palette.navigationSelectedContent.color
    }

    public var disabled: Color {
        palette.disabled.color
    }

    public var textDisabled: Color {
        palette.textDisabled.color
    }

    public var highlight: Color {
        palette.highlight.color
    }

    public var highlightSoft: Color {
        palette.highlightSoft.color
    }

    public var butter: Color {
        palette.butter.color
    }

    public var sky: Color {
        palette.sky.color
    }

    public var coral: Color {
        palette.coral.color
    }

    public var lavender: Color {
        palette.lavender.color
    }
}

/// Classic EnvironmentKey declarations (rather than `@Entry`) so the module also compiles with a
/// plain Swift toolchain that lacks the SwiftUI macro plugin.
private struct ThemeKey: EnvironmentKey {
    static let defaultValue: Theme = .matcha
}

private struct ColorsKey: EnvironmentKey {
    static let defaultValue = ResolvedColors(palette: .matchaLight)
}

public extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }

    var colors: ResolvedColors {
        get { self[ColorsKey.self] }
        set { self[ColorsKey.self] = newValue }
    }
}

private struct ThemeApplier: ViewModifier {
    let theme: Theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let colors = ResolvedColors(palette: theme.palette(isDark: colorScheme == .dark))
        content
            .environment(\.theme, theme)
            .environment(\.colors, colors)
            .tint(colors.accentStrong)
            .foregroundStyle(colors.textPrimary)
    }
}

public extension View {
    /// Install a theme at the root of a view tree. Resolves light/dark automatically.
    func theme(_ theme: Theme) -> some View {
        modifier(ThemeApplier(theme: theme))
    }
}
