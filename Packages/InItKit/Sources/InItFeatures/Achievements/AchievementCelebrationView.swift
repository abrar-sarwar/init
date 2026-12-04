import InItCore
import InItDesignSystem
import SwiftUI

/// The moment an achievement unlocks: the badge, what it was for, Milo's reaction and, when there is
/// one, the cosmetic it hands out. Shown by `AchievementCelebrationCoordinator`, never during a focus
/// session or while someone is editing. Motion is a short spring-in and, for the rarest tiers, the
/// badge's own shimmer; with Reduce Motion it is a cross-fade and nothing moves.
@MainActor
public struct AchievementCelebrationOverlay: View {
    private let coordinator: AchievementCelebrationCoordinator
    private let dependencies: AppDependencies
    private let openWardrobe: () -> Void
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(coordinator: AchievementCelebrationCoordinator, dependencies: AppDependencies, openWardrobe: @escaping () -> Void = {}) {
        self.coordinator = coordinator
        self.dependencies = dependencies
        self.openWardrobe = openWardrobe
    }

    public var body: some View {
        ZStack {
            if let celebration = coordinator.current, celebration.definition.isMajorMilestone {
                // Level 4: genuinely big moments get the full screen.
                MilestoneCelebrationView(celebration: celebration) { dismiss() }
                    .transition(.opacity)
                    .id(celebration.id)
            } else if let celebration = coordinator.current {
                scrim
                card(celebration)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.88).combined(with: .opacity))
                    .id(celebration.id)
            } else if let circle = coordinator.currentCircle {
                scrim
                CircleAchievementCelebrationCard(celebration: circle, remaining: coordinator.circleQueue.count) {
                    Task { await coordinator.dismissCurrentCircle() }
                }
                .transition(reduceMotion ? .opacity : .scale(scale: 0.88).combined(with: .opacity))
                .id(circle.id)
            }
        }
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: coordinator.current?.id.rawValue ?? coordinator.currentCircle?.id)
        .allowsHitTesting(coordinator.current != nil || coordinator.currentCircle != nil)
    }

    private var scrim: some View {
        colors.textPrimary.opacity(0.55)
            .ignoresSafeArea()
            .onTapGesture { dismiss() }
            .accessibilityHidden(true)
    }

    private func dismiss() {
        Task {
            if coordinator.current != nil {
                await coordinator.dismissCurrent()
            } else {
                await coordinator.dismissCurrentCircle()
            }
        }
    }

    private func card(_ celebration: AchievementCelebration) -> some View {
        let definition = celebration.definition
        let remaining = coordinator.queue.count
        return VStack(spacing: Spacing.md) {
            ZStack {
                if definition.rarity >= .rare {
                    ConfettiBurst(isActive: true, spread: 150, pieceCount: definition.rarity >= .epic ? 34 : 22)
                        .allowsHitTesting(false)
                }
                AchievementBadgeView(
                    artworkID: definition.artworkID, rarity: definition.rarity.badge, size: 148, animated: true
                )
            }
            .frame(height: Size.celebrationStage)
            VStack(spacing: Spacing.xs) {
                Text("Achievement unlocked")
                    .font(Typography.label).tracking(Typography.eyebrowTracking).textCase(.uppercase).foregroundStyle(colors.textSecondary)
                Text(definition.title).font(Typography.title2).foregroundStyle(colors.textPrimary).multilineTextAlignment(.center)
                Text(definition.detail).font(Typography.subheadline).foregroundStyle(colors.textSecondary).multilineTextAlignment(.center)
                Chip(definition.rarity.title, tone: .success)
            }
            HStack(alignment: .center, spacing: Spacing.sm) {
                MiloAvatarView(
                    state: definition.rarity >= .rare ? .celebrating : .proud,
                    size: Size.miloRow + Spacing.lg,
                    animated: !reduceMotion
                )
                .accessibilityHidden(true)
                SpeechBubble(definition.miloLine, tail: .leading, emphasized: true)
            }
            if !celebration.rewardNames.isEmpty {
                rewardPreview(celebration)
            }
            VStack(spacing: Spacing.sm) {
                Button("Nice") { dismiss() }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("achievement.celebration.dismiss")
                HStack(spacing: Spacing.sm) {
                    if !celebration.rewardNames.isEmpty {
                        Button("Wardrobe") {
                            openWardrobe()
                            dismiss()
                        }
                        .buttonStyle(.inIt(.secondary, fullWidth: true))
                        .accessibilityIdentifier("achievement.celebration.wardrobe")
                    }
                    ShareLink(item: "I earned \u{201C}\(definition.title)\u{201D} in InIt. \(definition.detail)") {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.inIt(.secondary, fullWidth: true))
                    .accessibilityIdentifier("achievement.celebration.share")
                }
                if remaining > 0 {
                    Text("\(remaining) more to see").font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: 380)
        .background(colors.surfaceElevated, in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous).stroke(colors.border, lineWidth: Size.hairline))
        .padding(.horizontal, Spacing.screenMargin)
        .achievementHaptic(trigger: celebration.id, rarity: definition.rarity)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Achievement unlocked: \(definition.title). \(definition.detail)")
        .accessibilityIdentifier("achievement.celebration")
    }

    /// Milo wearing what the achievement hands out.
    private func rewardPreview(_ celebration: AchievementCelebration) -> some View {
        var appearance = MiloAppearance.default
        for ref in celebration.rewardRefs {
            appearance[ref.slot] = ref.id
        }
        return HStack(spacing: Spacing.md) {
            MiloAvatarView(state: .happy, size: Size.miloRow + Spacing.sm, style: MiloStyle(appearance), animated: false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Unlocked for Milo").font(Typography.label).foregroundStyle(colors.textSecondary)
                Text(celebration.rewardNames.joined(separator: ", ")).font(Typography.headline).foregroundStyle(colors.textPrimary)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.sm)
        .background(colors.surfaceTinted, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// A success tap on arrival, firmer for the rarest tiers.
    func achievementHaptic(trigger: AchievementID, rarity: AchievementRarity) -> some View {
        #if os(iOS)
            sensoryFeedback(rarity >= .epic ? .impact(weight: .heavy) : .success, trigger: trigger)
        #else
            self
        #endif
    }
}
