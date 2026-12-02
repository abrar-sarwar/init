import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// "Circle achievements" on a circle's Activity tab: the badges the circle has earned and what it is working toward. Reads the
/// cached answer first (so it is there offline) and refreshes it. Nothing is shown until the circle has something to show or
/// a next step, so the tab stays short.
struct CircleAchievementsStrip: View {
    let circle: InItCore.Circle
    let dependencies: AppDependencies

    @State private var section: CircleAchievementSection?
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if let section {
                SectionHeader("Circle achievements", subtitle: "\(section.unlocked.count) of \(section.totalCount) earned together")
                Card(padding: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        if !section.unlocked.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: Spacing.md) {
                                    ForEach(section.unlocked) { entry in
                                        VStack(spacing: Spacing.xs) {
                                            AchievementBadgeView(artworkID: entry.artworkID, rarity: entry.rarity.badge, size: 52)
                                            Text(entry.title).font(Typography.caption).foregroundStyle(colors.textPrimary).lineLimit(2)
                                                .multilineTextAlignment(.center)
                                        }
                                        .frame(width: Size.achievementTile)
                                        .accessibilityElement(children: .combine)
                                        .accessibilityLabel("\(entry.title), \(entry.rarity.title)")
                                    }
                                }
                            }
                        }
                        if let next = section.next {
                            CircleNextAchievementRow(entry: next)
                        }
                    }
                }
                .accessibilityIdentifier("circle.achievements")
            }
        }
        .task(id: circle.id) { await load() }
    }

    private func load() async {
        func build() async {
            let states = await (try? dependencies.circleAchievements.states(viewer: dependencies.currentUserID, circleID: circle.id)) ?? []
            section = CircleAchievementSection.make(circles: [circle], states: states).first
        }
        // Only reads: opening a circle never spends the server's evaluation budget. Evaluation happens from the
        // achievements flow, for circles with something new.
        await build()
    }
}

#if os(iOS)
    #Preview("Circle achievements strip") {
        let circle = DevelopmentFixtures.commitmentCircle
        var dependencies = AppDependencies.preview
        dependencies.circleAchievements = InMemoryCircleAchievementRepository(
            seed: [DevelopmentFixtures.sampleCircleAchievementState(circleID: circle.id)],
            environment: CircleAchievementEnvironment(
                circles: { _ in [circle.id] }, role: { _, _ in .owner }, now: { DevelopmentFixtures.referenceDate }
            )
        )
        return ScrollView {
            CircleAchievementsStrip(circle: circle, dependencies: dependencies).padding(Spacing.screenMargin)
        }
        .theme(.matcha)
    }
#endif
