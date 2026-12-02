import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// One circle's achievements in the gallery: its picture and name, what it has earned (newest first) and the nearest thing it
/// is working toward. Compact; a locked one shows how close it is, never how far behind.
struct CircleAchievementSectionCard: View {
    let section: CircleAchievementSection
    @Environment(\.colors) private var colors

    var body: some View {
        Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    CircleAvatar(section.circle, size: .small).accessibilityHidden(true)
                    Text(section.circle.name).font(Typography.headline).foregroundStyle(colors.textPrimary).lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(section.unlocked.count) of \(section.totalCount)").font(Typography.caption)
                        .foregroundStyle(colors.textSecondary)
                }
                if !section.unlocked.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Spacing.md) {
                            ForEach(section.unlocked) { entry in
                                VStack(spacing: Spacing.xs) {
                                    AchievementBadgeView(artworkID: entry.artworkID, rarity: entry.rarity.badge, size: 56)
                                    Text(entry.title).font(Typography.caption).foregroundStyle(colors.textPrimary).lineLimit(2)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(width: Size.achievementTile)
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel("\(entry.title), \(entry.rarity.title), earned by \(entry.circleName)")
                            }
                        }
                    }
                }
                if let next = section.next {
                    CircleNextAchievementRow(entry: next)
                }
            }
        }
        .accessibilityIdentifier("achievements.circle.\(section.circle.id.rawValue.uuidString)")
    }
}

/// "Next up": a small locked badge, its name and a progress bar with the count in words.
struct CircleNextAchievementRow: View {
    let entry: CircleAchievementEntry
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Spacing.md) {
            AchievementBadgeView(artworkID: entry.artworkID, rarity: entry.rarity.badge, state: .locked(progress: entry.fraction), size: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Next: \(entry.title)").font(Typography.subheadline).foregroundStyle(colors.textPrimary).lineLimit(1)
                ProgressBar(progress: entry.fraction)
                Text(entry.target <= 1 ? entry.detail : "\(entry.progress.formatted()) of \(entry.target.formatted())")
                    .font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Next: \(entry.title). \(entry.progress) of \(entry.target)")
    }
}

#if os(iOS)
    #Preview("Circle achievements in the gallery") {
        let circle = DevelopmentFixtures.commitmentCircle
        let sections = CircleAchievementSection.make(
            circles: [circle, DevelopmentFixtures.morningRunners],
            states: [DevelopmentFixtures.sampleCircleAchievementState(circleID: circle.id)]
        )
        return ScrollView {
            VStack(spacing: Spacing.md) {
                ForEach(sections) { CircleAchievementSectionCard(section: $0) }
            }
            .padding(Spacing.screenMargin)
        }
        .theme(.matcha)
    }
#endif
