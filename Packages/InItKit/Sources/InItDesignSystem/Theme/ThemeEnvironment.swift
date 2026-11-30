import SwiftUI

/// The resolved colors for the current appearance. Views read `@Environment(\.colors)`.
public struct ResolvedColors: Sendable, Hashable {
    public let palette: Palette

    public init(palette: Palette) {
        self.palette = palette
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
