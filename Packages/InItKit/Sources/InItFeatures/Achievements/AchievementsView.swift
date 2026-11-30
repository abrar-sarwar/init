import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
public final class AchievementsViewModel {
    public struct Row: Identifiable, Sendable {
        public let achievement: Achievement
        public let earnedAt: Date?
        public let progress: Int
        public let rewards: [String]
        public var id: AchievementID {
            achievement.id
        }
    }

    public private(set) var rows: [Row] = []
    public private(set) var isLoaded = false
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var earnedCount: Int {
        rows.filter { $0.earnedAt != nil }.count
    }

    public func load() async {
        let summary = await AchievementCenter(dependencies: dependencies).refresh()
        let earned = Dictionary(summary.earned.map { ($0.achievementID, $0.earnedAt) }, uniquingKeysWith: { first, _ in first })
        rows = AchievementCatalog.all.map { achievement in
            Row(
                achievement: achievement,
                earnedAt: earned[achievement.id],
                progress: achievement.progress(summary.stats),
                rewards: dependencies.cosmetics.items.filter { $0.unlock == .achievement(achievement.id) }.map(\.name)
            )
        }
        isLoaded = true
    }
}

/// Everything there is to earn. No streaks, nothing that can be lost.
@MainActor
public struct AchievementsView: View {
    @State private var viewModel: AchievementsViewModel
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss

    public init(viewModel: AchievementsViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    HStack(spacing: Spacing.md) {
                        MiloAvatarView(state: viewModel.earnedCount > 0 ? .proud : .encouraging, size: Size.miloCompanion, grounded: true)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("\(viewModel.earnedCount) of \(viewModel.rows.count) earned").font(Typography.title2)
                                .foregroundStyle(colors.textPrimary)
                            Text("Earned by showing up. Nothing here can be lost, and nothing is for sale.")
                                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        }
                    }
                    .padding(.vertical, Spacing.sm)
                    ForEach(viewModel.rows) { row in
                        Card(padding: Spacing.md, tinted: row.earnedAt != nil) {
                            HStack(alignment: .top, spacing: Spacing.md) {
                                IconBadge(
                                    systemImage: row.achievement.symbolName,
                                    tint: row.earnedAt != nil ? .butter : .neutral,
                                    isSelected: false
                                )
                                .opacity(row.earnedAt != nil ? 1 : 0.6)
                                VStack(alignment: .leading, spacing: Spacing.xs) {
                                    Text(row.achievement.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                                    Text(row.achievement.detail).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                                    if let earnedAt = row.earnedAt {
                                        Chip(
                                            "Earned \(earnedAt.formatted(date: .abbreviated, time: .omitted))",
                                            systemImage: "checkmark",
                                            tone: .success
                                        )
                                    } else if row.achievement.threshold > 1 {
                                        ProgressBar(progress: Double(row.progress) / Double(row.achievement.threshold))
                                        Text("\(row.progress) of \(row.achievement.threshold)").font(Typography.caption)
                                            .foregroundStyle(colors.textTertiary)
                                    }
                                    if !row.rewards.isEmpty {
                                        Label(
                                            "\(row.earnedAt == nil ? "Unlocks" : "Unlocked"): \(row.rewards.joined(separator: ", "))",
                                            systemImage: "gift"
                                        )
                                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                                    }
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("achievement.\(row.achievement.id.rawValue)")
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            .navigationTitle("Achievements")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("achievements.done") }
            }
        }
        .task { await viewModel.load() }
        .accessibilityIdentifier("screen.achievements")
    }
}
