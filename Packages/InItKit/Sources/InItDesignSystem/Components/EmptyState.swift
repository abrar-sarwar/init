import SwiftUI

/// A small scene for a screen with nothing on it yet. Each one is drawn from Milo and a prop, not
/// from an icon, and is hidden from assistive technology: the title and message carry the meaning.
public enum EmptyIllustration: Sendable, Hashable {
    /// Milo on his own, in the given mood.
    case milo(MiloAnimationState)
    /// Milo beside a patch of soil with a first sprout. "Something good starts here."
    case garden
    /// Milo sitting in an otherwise empty pod. "Find your people whenever you're ready."
    case emptyPod
    /// Milo dozing. Nothing needs you right now.
    case sleepy
    /// Milo holding the two ends of an unplugged cord.
    case offline
    /// Milo looking for something.
    case search
}

/// Friendly placeholder for screens that have nothing to show yet, and for errors.
/// Error copy should say what happened and what to do; the illustration never softens that.
public struct EmptyState: View {
    private let illustration: EmptyIllustration
    private let title: String
    private let message: String
    private let actionTitle: String?
    private let action: (() -> Void)?
    @Environment(\.colors) private var colors

    public init(
        _ illustration: EmptyIllustration,
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.illustration = illustration
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    /// Call sites written against symbol names keep working; the symbol picks the nearest scene.
    public init(systemImage: String, title: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.init(Self.illustration(for: systemImage), title: title, message: message, actionTitle: actionTitle, action: action)
    }

    static func illustration(for systemImage: String) -> EmptyIllustration {
        switch systemImage {
        case "wifi.exclamationmark", "wifi.slash", "exclamationmark.triangle": .offline
        case "person.3", "person.2", "bubble.left.and.bubble.right": .emptyPod
        case "target", "sparkles", "leaf", "flag": .garden
        case "magnifyingglass": .search
        case "bell", "bell.slash", "moon.zzz", "tray": .sleepy
        default: .milo(.curious)
        }
    }

    public var body: some View {
        VStack(spacing: Spacing.md) {
            EmptyIllustrationView(illustration)
                .frame(height: 132)
                .accessibilityHidden(true)
            Text(title).font(Typography.title3).foregroundStyle(colors.textPrimary).multilineTextAlignment(.center)
            Text(message)
                .font(Typography.subheadline)
                .foregroundStyle(colors.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.inItTertiary).padding(.top, Spacing.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.lg)
    }
}

/// The drawing for an `EmptyIllustration`. Usable on its own in headers and cards.
public struct EmptyIllustrationView: View {
    private let illustration: EmptyIllustration
    private let size: CGFloat
    @Environment(\.colors) private var colors

    public init(_ illustration: EmptyIllustration, size: CGFloat = 88) {
        self.illustration = illustration
        self.size = size
    }

    public var body: some View {
        ZStack {
            switch illustration {
            case let .milo(state):
                MiloAvatarView(state: state, size: size, grounded: true)
            case .garden:
                garden
            case .emptyPod:
                PodView(
                    members: [PodMember(id: "you", name: "You", style: style)],
                    animated: true,
                    width: size * 2.6,
                    maximumPeaSize: size * 0.86
                )
            case .sleepy:
                MiloAvatarView(state: .sleepy, size: size, grounded: true)
            case .offline:
                offline
            case .search:
                MiloAvatarView(state: .curious, size: size, grounded: true)
            }
        }
    }

    @Environment(\.miloStyle) private var style

    private var garden: some View {
        HStack(alignment: .bottom, spacing: size * 0.1) {
            MiloAvatarView(state: .curious, size: size, grounded: true)
            ZStack(alignment: .bottom) {
                // A mound of soil with one sprout.
                Ellipse().fill(colors.surfaceTinted).frame(width: size * 0.95, height: size * 0.3)
                Capsule().fill(colors.highlight).frame(width: size * 0.05, height: size * 0.3).offset(y: -size * 0.18)
                LeafShape().fill(colors.highlight).frame(width: size * 0.22, height: size * 0.16)
                    .offset(x: size * 0.11, y: -size * 0.42)
                LeafShape().fill(colors.progress).frame(width: size * 0.18, height: size * 0.13)
                    .scaleEffect(x: -1)
                    .offset(x: -size * 0.09, y: -size * 0.34)
            }
            .padding(.bottom, size * 0.03)
        }
    }

    private var offline: some View {
        ZStack {
            MiloAvatarView(state: .concerned, size: size, grounded: true)
            // Two ends of a cord that don't meet.
            Group {
                Capsule().fill(colors.textTertiary).frame(width: size * 0.42, height: size * 0.05)
                    .offset(x: -size * 0.92, y: size * 0.2)
                RoundedRectangle(cornerRadius: 3).fill(colors.textSecondary).frame(width: size * 0.14, height: size * 0.16)
                    .offset(x: -size * 0.66, y: size * 0.2)
                Capsule().fill(colors.textTertiary).frame(width: size * 0.42, height: size * 0.05)
                    .offset(x: size * 0.92, y: size * 0.2)
                RoundedRectangle(cornerRadius: 3).fill(colors.textSecondary).frame(width: size * 0.14, height: size * 0.16)
                    .offset(x: size * 0.66, y: size * 0.2)
            }
        }
    }
}

// Previews use the SwiftUI macro plugin, which only ships with Xcode. Guarded so plain
// `swift build` on macOS (used for CI-less verification) still succeeds.
#if os(iOS)
    #Preview("Empty states") {
        ScrollView {
            VStack(spacing: Spacing.xl) {
                EmptyState(
                    .garden,
                    title: "Something good starts here.",
                    message: "Pick one thing that matters to you.",
                    actionTitle: "Create a goal"
                ) {}
                EmptyState(.emptyPod, title: "Find your people whenever you're ready.", message: "Start a circle or join one.")
                EmptyState(.sleepy, title: "All caught up.", message: "Nothing needs you right now.")
                EmptyState(.offline, title: "We're offline.", message: "Your saved progress is still here.")
            }
        }
        .theme(.matcha)
    }
#endif
