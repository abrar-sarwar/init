import Foundation
import InItCore

/// Works out what the signed-in user has earned from their own data, records it, and hands out the
/// free cosmetics that go with it. Safe to call often: recording and granting are idempotent.
///
/// ⚠️ In development the device decides. With a backend the same rules run server-side and this
/// becomes a read of the result.
public struct AchievementCenter: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func stats() async -> AchievementStats {
        let userID = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        var goals = await (try? dependencies.goals.goals(ownedBy: userID)) ?? []
        if let maintenance = dependencies.goalMaintenance {
            goals += await maintenance.archivedGoals(ownedBy: userID)
        }
        var entries: [ProgressEntry] = []
        for goal in goals {
            entries += await (try? dependencies.goals.entries(for: goal.id)) ?? []
        }
        var stats = AchievementStats.progressStats(goals: goals, entries: entries, calendar: dependencies.engine.calendar, now: now)
        stats.circlesJoined = await ((try? dependencies.circles.circles(containing: userID)) ?? []).count
        let challenges = await ChallengeService(dependencies: dependencies).achievementCounts()
        stats.challengesJoined = challenges.joined
        stats.challengesCompleted = challenges.completed
        stats.communityContributions = challenges.contributions
        return stats
    }

    public struct Summary: Sendable {
        public let stats: AchievementStats
        public let earned: [EarnedAchievement]
        public let newlyEarned: [Achievement]
    }

    /// Records anything newly earned and returns it so the UI can celebrate.
    @discardableResult
    public func refresh() async -> Summary {
        let userID = dependencies.currentUserID
        let stats = await stats()
        let already = await dependencies.achievements.earned(for: userID)
        let fresh = AchievementEngine.newlyEarned(
            stats: stats,
            alreadyEarned: Set(already.map(\.achievementID)),
            now: dependencies.dateProvider.now()
        )
        if !fresh.isEmpty {
            await dependencies.achievements.record(fresh, for: userID)
        }
        // Reconcile rewards for everything earned, not only what is new: if an earlier run recorded
        // the achievement but stopped before the grant, this run completes it. Granting is idempotent.
        let rewards = (already + fresh).reduce(into: Set<CosmeticRef>()) {
            $0.formUnion(dependencies.cosmetics.rewards(for: $1.achievementID))
        }
        if !rewards.isEmpty {
            await dependencies.achievements.grant(rewards, to: userID)
        }
        return Summary(
            stats: stats,
            earned: already + fresh,
            newlyEarned: fresh.compactMap { AchievementCatalog.achievement($0.achievementID) }
        )
    }
}
