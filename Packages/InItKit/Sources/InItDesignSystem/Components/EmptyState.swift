import SwiftUI

/// Friendly placeholder for screens that have nothing to show yet.
public struct EmptyState: View {
    private let systemImage: String
    private let title: String
    private let message: String
    private let actionTitle: String?
    private let action: (() -> Void)?
    @Environment(\.colors) private var colors

    public init(systemImage: String, title: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: systemImage)
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(colors.accentStrong)
                .padding(Spacing.lg)
                .background(colors.accentSoft, in: Circle())
            Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
            Text(message)
                .font(Typography.subheadline)
                .foregroundStyle(colors.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.inItTertiary).padding(.top, Spacing.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Spacing.xl)
    }
}

// Previews use the SwiftUI macro plugin, which only ships with Xcode. Guarded so plain
// `swift build` on macOS (used for CI-less verification) still succeeds.
#if os(iOS)
    #Preview("Empty state") {
        EmptyState(
            systemImage: "person.3",
            title: "No circles yet",
            message: "Start one with friends or discover a community.",
            actionTitle: "Explore"
        ) {}
            .theme(.matcha)
    }
#endif
