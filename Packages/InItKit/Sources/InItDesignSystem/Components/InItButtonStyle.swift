import SwiftUI

public enum ButtonVariant: Sendable {
    case primary
    case secondary
    case tertiary
    case destructive
}

public struct InItButtonStyle: ButtonStyle {
    let variant: ButtonVariant
    let fullWidth: Bool
    @Environment(\.colors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ variant: ButtonVariant = .primary, fullWidth: Bool = false) {
        self.variant = variant
        self.fullWidth = fullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.bodyEmphasis)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.md)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .foregroundStyle(foreground)
            .background(background(pressed: configuration.isPressed), in: Capsule())
            .overlay {
                if variant == .secondary {
                    Capsule().strokeBorder(colors.accentStrong.opacity(0.6), lineWidth: 1.5)
                }
            }
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.snappy(reduceMotion: reduceMotion), value: configuration.isPressed)
            .contentShape(Capsule())
    }

    private var foreground: Color {
        switch variant {
        case .primary: colors.textOnAccent
        case .secondary, .tertiary: colors.accentStrong
        case .destructive: colors.danger
        }
    }

    private func background(pressed: Bool) -> Color {
        let base: Color = switch variant {
        case .primary: colors.accent
        case .secondary: .clear
        case .tertiary: colors.accentSoft
        case .destructive: colors.danger.opacity(0.12)
        }
        return pressed ? base.opacity(0.85) : base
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
        }
        .padding()
        .theme(.matcha)
    }
#endif
