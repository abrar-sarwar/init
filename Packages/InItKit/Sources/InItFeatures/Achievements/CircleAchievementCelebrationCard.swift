import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// The moment a circle unlocks something: the circle's picture, the achievement's art, a line from Milo and, when the circle
/// received one, a preview of the decoration on its pod. Shown once per member by `AchievementCelebrationCoordinator`. Warm
/// and about the group: it never says who kept what, or what anyone missed.
@MainActor
struct CircleAchievementCelebrationCard: View {
    let celebration: CircleAchievementCelebration
    let remaining: Int
    let dismiss: () -> Void
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let definition = celebration.definition
        VStack(spacing: Spacing.md) {
            ZStack {
                if definition.rarity >= .rare {
                    ConfettiBurst(isActive: true, spread: 150, pieceCount: definition.rarity >= .epic ? 34 : 22)
                        .allowsHitTesting(false)
                }
                HStack(spacing: Spacing.md) {
                    CircleAvatar(celebration.circle, size: .large)
                        .accessibilityHidden(true)
                    AchievementBadgeView(artworkID: definition.artworkID, rarity: definition.rarity.badge, size: 124, animated: true)
                }
            }
            .frame(height: Size.celebrationStage)
            VStack(spacing: Spacing.xs) {
                Text("Your circle did it")
                    .font(Typography.label).tracking(Typography.eyebrowTracking).textCase(.uppercase).foregroundStyle(colors.textSecondary)
                Text(definition.title).font(Typography.title2).foregroundStyle(colors.textPrimary).multilineTextAlignment(.center)
                Text(definition.detail).font(Typography.subheadline).foregroundStyle(colors.textSecondary).multilineTextAlignment(.center)
                HStack(spacing: Spacing.xs) {
                    Chip(celebration.circle.name, tone: .neutral)
                    Chip(definition.rarity.title, tone: .success)
                }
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
            if let decorationID = celebration.rewardDecorationID, let name = celebration.rewardName {
                decoration(id: decorationID, name: name)
            }
            if !celebration.memberRewardNames.isEmpty {
                Text(
                    "You took part, so you earned \(celebration.memberRewardNames.joined(separator: " and ")). Wear it from your profile. Others can see it."
                )
                .font(Typography.caption).foregroundStyle(colors.textSecondary).multilineTextAlignment(.center)
                .accessibilityIdentifier("circle.achievement.celebration.memberReward")
            }
            VStack(spacing: Spacing.sm) {
                Button("Nice") { dismiss() }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("circle.achievement.celebration.dismiss")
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
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Your circle \(celebration.circle.name) earned \(definition.title). \(definition.detail)")
        .accessibilityIdentifier("circle.achievement.celebration")
    }

    /// An empty pod wearing the decoration, so nobody's face is part of the preview.
    private func decoration(id: String, name: String) -> some View {
        HStack(spacing: Spacing.md) {
            PodView(members: [], isClosed: true, animated: false, width: 120, decorationID: id)
                .frame(width: 120)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("New for your pod").font(Typography.label).foregroundStyle(colors.textSecondary)
                Text(name).font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text("The owner or an admin can add it in the circle's settings.")
                    .font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.sm)
        .background(colors.surfaceTinted, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

#if os(iOS)
    #Preview("Circle celebration") {
        let circle = DevelopmentFixtures.commitmentCircle
        let definition = CircleAchievementCatalog.definition(.circleSteadyWeek)!
        let unlock = CircleAchievementUnlock(
            circleID: circle.id, achievementID: definition.id, unlockedAt: DevelopmentFixtures.referenceDate, version: 1,
            evidence: CircleAchievementEvidence(memberCount: 3, daySpan: 7, version: 1)
        )
        return CircleAchievementCelebrationCard(
            celebration: CircleAchievementCelebration(
                circle: circle, unlock: unlock, definition: definition, rewardName: "Fireflies", rewardDecorationID: "fireflies",
                memberRewardNames: ["Steady week banner"]
            ),
            remaining: 1,
            dismiss: {}
        )
        .theme(.matcha)
    }
#endif
