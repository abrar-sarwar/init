import SwiftUI

/// Compact label for categories, filters and statuses.
public struct Chip: View {
    public enum Tone: Sendable { case neutral, accent, selected, success, warning, danger, info }

    private let title: String
    private let systemImage: String?
    private let tone: Tone
    @Environment(\.colors) private var colors

    public init(_ title: String, systemImage: String? = nil, tone: Tone = .neutral) {
        self.title = title
        self.systemImage = systemImage
        self.tone = tone
    }

    public var body: some View {
        HStack(spacing: Spacing.xs) {
            if let systemImage {
                Image(systemName: systemImage).imageScale(.small)
            }
            Text(title).lineLimit(1)
        }
        .fixedSize()
        .font(Typography.caption)
        .padding(.horizontal, Spacing.sm + Spacing.xxs)
        .padding(.vertical, Spacing.xs + Spacing.xxs)
        .foregroundStyle(foreground)
        .background(background, in: Capsule())
    }

    private var foreground: Color {
        switch tone {
        case .neutral: colors.textSecondary
        case .accent: colors.textOnAccent
        case .selected: colors.textOnSelected
        case .success: colors.success
        case .warning: colors.warning
        case .danger: colors.danger
        case .info: colors.info
        }
    }

    private var background: Color {
        switch tone {
        case .neutral: colors.surfaceTinted
        case .accent: colors.accent
        case .selected: colors.selected
        case .success: colors.success.opacity(0.14)
        case .warning: colors.warning.opacity(0.16)
        case .danger: colors.danger.opacity(0.14)
        case .info: colors.info.opacity(0.14)
        }
    }
}

// Previews use the SwiftUI macro plugin, which only ships with Xcode. Guarded so plain
// `swift build` on macOS (used for CI-less verification) still succeeds.
#if os(iOS)
    #Preview("Chips") {
        HStack {
            Chip("Fitness", systemImage: "figure.run")
            Chip("Public", systemImage: "globe", tone: .accent)
            Chip("Joined", tone: .selected)
            Chip("Device", tone: .success)
            Chip("Inferred", tone: .info)
        }
        .padding()
        .theme(.matcha)
    }
#endif
