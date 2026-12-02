import SwiftUI

public enum ButtonVariant: Sendable {
    /// Forest green with cream text. The one thing to do next.
    case primary
    /// Outlined. A real alternative to the primary action.
    case secondary
    /// Soft pea fill. Low-key actions inside cards.
    case tertiary
    case destructive
}

public struct InItButtonStyle: ButtonStyle {
    let variant: ButtonVariant
    let fullWidth: Bool
    @Environment(\.colors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    public init(_ variant: ButtonVariant = .primary, fullWidth: Bool = false) {
        self.variant = variant
        self.fullWidth = fullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.headline)
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.md + Spacing.xxs)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: Size.minimumTouchTarget)
            .foregroundStyle(foreground)
            .background(background(pressed: configuration.isPressed), in: Capsule())
            .overlay {
                if variant == .secondary {
                    Capsule().strokeBorder(isEnabled ? colors.accentStrong : colors.disabled, lineWidth: 1.5)
                }
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.snappy(reduceMotion: reduceMotion), value: configuration.isPressed)
            .contentShape(Capsule())
    }

    private var foreground: Color {
        guard isEnabled else { return colors.textDisabled }
        return switch variant {
        case .primary: colors.textOnAccent
        case .secondary, .tertiary: colors.accentStrong
        case .destructive: colors.danger
        }
    }

    private func background(pressed: Bool) -> Color {
        guard isEnabled else { return variant == .secondary ? .clear : colors.disabled }
        let base: Color = switch variant {
        case .primary: colors.accent
        case .secondary: .clear
        case .tertiary: colors.accentSoft
        case .destructive: colors.danger.opacity(0.12)
        }
        if pressed {
            return variant == .primary ? colors.accentStrong : base.opacity(0.7)
        }
        return base
    }
}

public extension ButtonStyle where Self == InItButtonStyle {
    static var inItPrimary: InItButtonStyle {
        InItButtonStyle(.primary)
    }

    static var inItSecondary: InItButtonStyle {
        InItButtonStyle(.secondary)
    }

    static var inItTertiary: InItButtonStyle {
        InItButtonStyle(.tertiary)
    }

    static func inIt(_ variant: ButtonVariant, fullWidth: Bool = false) -> InItButtonStyle {
        InItButtonStyle(variant, fullWidth: fullWidth)
    }
}

/// A round icon-only action (quick check-in, send). Always at least a 44pt target.
public struct RoundIconButtonStyle: ButtonStyle {
    public enum Tone: Sendable { case primary, soft, done }

    let tone: Tone
    let diameter: CGFloat
    @Environment(\.colors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    public init(_ tone: Tone = .primary, diameter: CGFloat = Size.minimumTouchTarget) {
        self.tone = tone
        self.diameter = diameter
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.bold))
            // The circle has a fixed size, so its glyph stops growing with the text size where it would no longer fit.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(isEnabled ? foreground : colors.textDisabled)
            .frame(width: diameter, height: diameter)
            .background(isEnabled ? background : colors.disabled, in: Circle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .animation(Motion.snappy(reduceMotion: reduceMotion), value: configuration.isPressed)
            .contentShape(Circle())
    }

    private var foreground: Color {
        switch tone {
        case .primary: colors.textOnAccent
        case .soft: colors.accentStrong
        case .done: colors.textOnSelected
        }
    }

    private var background: Color {
        switch tone {
        case .primary: colors.accent
        case .soft: colors.accentSoft
        case .done: colors.selected
        }
    }
}

// Previews use the SwiftUI macro plugin, which only ships with Xcode. Guarded so plain
// `swift build` on macOS (used for CI-less verification) still succeeds.
#if os(iOS)
    #Preview("Buttons") {
        VStack(spacing: Spacing.md) {
            Button("Primary") {}.buttonStyle(.inItPrimary)
            Button("Secondary") {}.buttonStyle(.inItSecondary)
            Button("Tertiary") {}.buttonStyle(.inItTertiary)
            Button("Destructive") {}.buttonStyle(.inIt(.destructive))
            Button("Full width, disabled") {}.buttonStyle(.inIt(.primary, fullWidth: true)).disabled(true)
            Button {} label: { Image(systemName: "plus") }.buttonStyle(RoundIconButtonStyle())
        }
        .padding()
        .theme(.matcha)
    }
#endif
