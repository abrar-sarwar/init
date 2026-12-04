import InItCore
import InItDesignSystem
import SwiftUI

// MARK: - Artwork

/// The picture on a notification: a person, a circle, Milo moving, or a drawn badge. Never an emoji.
struct NotificationArtworkView: View {
    let notification: InItNotification
    var size: CGFloat = Size.miloRow
    var animated = true
    @Environment(\.colors) private var colors

    var body: some View {
        Group {
            switch notification.artwork {
            case let .person(name, url):
                Avatar(initials: Self.initials(name), url: url, size: size)
            case let .circle(_, name):
                circleArt(name)
            case let .milo(mood):
                MiloAvatarView(state: Self.miloState(mood, kind: notification.kind), size: size * 1.15, animated: animated)
                    .frame(width: size, height: size)
            case let .achievement(artworkID, _):
                AchievementBadgeView(artworkID: artworkID, rarity: .rare, size: size, animated: animated)
            case let .symbol(name):
                Image(systemName: name)
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(colors.textOnSelected)
                    .frame(width: size, height: size)
                    .background(colors.selected, in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }

    /// A circle's mark: its initials on the forest-green squircle, with a pea tucked in the corner.
    private func circleArt(_ name: String) -> some View {
        Text(Self.initials(name))
            .font(.system(size: size * 0.36, weight: .heavy, design: .rounded))
            .foregroundStyle(colors.textOnSelected)
            .frame(width: size, height: size)
            .background(colors.selected, in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                PeaGlyph(size: size * 0.38)
                    .offset(x: size * 0.1, y: size * 0.1)
            }
    }

    static func initials(_ name: String) -> String {
        let words = name.split(separator: " ").prefix(2)
        let letters = words.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    static func miloState(_ mood: MiloMood, kind: NotificationKind) -> MiloAnimationState {
        switch (mood, kind) {
        case (_, .milo): .waving
        case (_, .focusComplete): .excited
        case (.cheering, _): .celebrating
        case (.thinking, _): .curious
        case (.sleepy, _): .sleepy
        case (.happy, _): .happy
        }
    }
}

// MARK: - Level 2: social banner

/// A compact floating card: who or what, one line of what happened, and the actions it offers.
struct NotificationBannerCard: View {
    let notification: InItNotification
    let waiting: Int
    let onAction: (NotificationAction) -> Void
    @Environment(\.colors) private var colors
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            NotificationArtworkView(notification: notification, size: Size.miloRow)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Text(notification.title)
                        .font(Typography.subheadline.weight(.bold))
                        .foregroundStyle(colors.textPrimary)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                    Spacer(minLength: Spacing.xs)
                    if notification.foldedCount > 1 {
                        Text("+\(notification.foldedCount - 1)")
                            .font(Typography.label)
                            .foregroundStyle(colors.textOnSelected)
                            .padding(.horizontal, Spacing.xs)
                            .padding(.vertical, Spacing.xxs)
                            .background(colors.selected, in: Capsule())
                    }
                }
                if !notification.body.isEmpty {
                    Text(notification.body)
                        .font(Typography.footnote)
                        .foregroundStyle(colors.textSecondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                }
                if !notification.actions.isEmpty {
                    HStack(spacing: Spacing.xs) {
                        ForEach(notification.actions, id: \.self) { action in
                            Button(action.title) { onAction(action) }
                                .buttonStyle(BannerActionStyle(primary: action == notification.actions.first))
                                .accessibilityIdentifier("banner.action.\(action.rawValue)")
                        }
                    }
                    .padding(.top, Spacing.xs)
                }
            }
        }
        .padding(Spacing.md)
        .bannerSurface()
        .overlay(alignment: .bottom) {
            // Another one is waiting: a sliver of the next card peeks out underneath.
            if waiting > 0 {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .fill(colors.surfaceElevated.opacity(0.7))
                    .frame(height: Spacing.sm)
                    .padding(.horizontal, Spacing.lg)
                    .offset(y: Spacing.sm - Spacing.xxs)
                    .zIndex(-1)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct BannerActionStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.colors) private var colors

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.footnoteStrong)
            .foregroundStyle(primary ? colors.textOnSelected : colors.textPrimary)
            .padding(.horizontal, Spacing.md)
            .frame(minHeight: Size.minimumTouchTarget - Spacing.md)
            .background(primary ? colors.selected : colors.surfaceTinted, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .contentShape(Capsule())
    }
}

// MARK: - Level 3: celebration banner

/// A bigger card for something worth a moment: Milo reacting, a burst of leaves, a confident line.
struct NotificationCelebrationCard: View {
    let notification: InItNotification
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @State private var burst = false

    var body: some View {
        HStack(spacing: Spacing.md) {
            ZStack {
                if !reduceMotion {
                    ConfettiBurst(isActive: burst, spread: 90, pieceCount: 16)
                        .allowsHitTesting(false)
                }
                NotificationArtworkView(notification: notification, size: Size.miloCompanion * 0.75)
            }
            .frame(width: Size.miloCompanion * 0.8, height: Size.miloCompanion * 0.8)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(notification.title)
                    .font(Typography.title3)
                    .foregroundStyle(colors.textPrimary)
                    .lineLimit(2)
                if !notification.body.isEmpty {
                    Text(notification.body)
                        .font(Typography.footnote)
                        .foregroundStyle(colors.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .bannerSurface(emphasis: true)
        .onAppear { burst = true }
    }
}

// MARK: - Level 1: micro feedback

/// A small pill that confirms an ordinary action and fades on its own.
struct MicroFeedbackPill: View {
    let feedback: MicroFeedback
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: feedback.symbolName)
                .font(Typography.footnoteStrong)
                .foregroundStyle(feedback.tone == .info ? colors.textPrimary : colors.textOnSelected)
                .frame(width: Spacing.xl, height: Spacing.xl)
                .background(feedback.tone == .info ? colors.surfaceTinted : colors.selected, in: Circle())
                .scaleEffect(drawn || reduceMotion ? 1 : 0.4)
                .rotationEffect(.degrees(drawn || reduceMotion ? 0 : -30))
            Text(feedback.text)
                .font(Typography.footnoteStrong)
                .foregroundStyle(colors.textPrimary)
                .lineLimit(2)
        }
        .padding(.leading, Spacing.xs)
        .padding(.trailing, Spacing.md)
        .padding(.vertical, Spacing.xs)
        .background(colors.surfaceElevated, in: Capsule())
        .overlay(Capsule().strokeBorder(colors.border, lineWidth: Size.hairline))
        .shadow(color: colors.shadow, radius: Elevation.cardShadowRadius, y: Elevation.cardShadowY)
        .onAppear {
            withAnimation(Motion.bouncy(reduceMotion: reduceMotion)?.delay(0.05)) { drawn = true }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Surface

private struct BannerSurface: ViewModifier {
    let emphasis: Bool
    @Environment(\.colors) private var colors

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .fill(colors.surfaceElevated)
                    .overlay(alignment: .leading) {
                        // The forest-green edge that makes it InIt's at a glance.
                        LinearGradient(
                            colors: [colors.selected.opacity(emphasis ? 0.35 : 0.22), colors.selected.opacity(0)],
                            startPoint: .leading, endPoint: .trailing
                        )
                        .frame(maxWidth: emphasis ? .infinity : Size.miloCompanion * 1.6)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    }
            }
            .overlay(
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .strokeBorder(colors.selected.opacity(emphasis ? 0.5 : 0.25), lineWidth: Size.hairline)
            )
            .shadow(color: colors.shadow, radius: Elevation.floatingShadowRadius, y: Elevation.floatingShadowY)
    }
}

extension View {
    func bannerSurface(emphasis: Bool = false) -> some View {
        modifier(BannerSurface(emphasis: emphasis))
    }
}
