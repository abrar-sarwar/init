import Foundation
import InItCore

/// Gathers a person's own records into one log. Every line comes from a store; nothing is made up.
public struct ActivityLogService: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    /// How far back meals are read for the log.
    static let mealWindow: TimeInterval = 90 * 86_400

    /// The whole log, newest first, from goals and entries the caller already holds.
    public func items(
        goals: [Goal],
        entries: [GoalID: [ProgressEntry]],
        earned: [EarnedAchievement],
        now: Date
    ) async -> [ActivityLogItem] {
        let meals = await dependencies.nutrition.entries(
            for: dependencies.currentUserID,
            in: DateInterval(start: now.addingTimeInterval(-Self.mealWindow), end: now.addingTimeInterval(1))
        )
        let achievements = earned.compactMap { record in
            AchievementCatalog.achievement(record.achievementID).map { (achievement: $0, earnedAt: record.earnedAt) }
        }
        return ActivityLogBuilder.items(
            from: ActivityLogBuilder.Input(goals: goals, entries: entries, meals: meals, achievements: achievements),
            engine: dependencies.engine,
            now: now
        )
    }

    /// The whole log, reading everything it needs. Archived goals keep their history in it.
    public func load() async -> [ActivityLogItem] {
        let now = dependencies.dateProvider.now()
        var goals = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
        if let archive = dependencies.goalMaintenance {
            let archived = await archive.archivedGoals(ownedBy: dependencies.currentUserID)
            goals += archived.filter { old in !goals.contains { $0.id == old.id } }
        }
        var entries: [GoalID: [ProgressEntry]] = [:]
        for goal in goals {
            entries[goal.id] = await (try? dependencies.goals.entries(for: goal.id)) ?? []
        }
        let earned = await dependencies.achievements.earned(for: dependencies.currentUserID)
        return await items(goals: goals, entries: entries, earned: earned, now: now)
    }
}
