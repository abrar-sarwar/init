import Foundation

/// One row of a circle leaderboard. Scores are consistency toward each person's *own* commitments
/// (0…1), never raw output, so a beginner and an expert compete on showing up.
public struct LeaderboardEntry: Identifiable, Sendable, Hashable {
    public let userID: UserID
    public let score: Double
    public let completedGoals: Int
    public let countedGoals: Int
    /// 1-based; members with equal scores share a rank.
    public let rank: Int
    public var id: UserID {
        userID
    }
}

/// Deterministic, opt-in ranking with hard safety exclusions.
public enum LeaderboardEngine {
    /// Leaderboards are never available for circles focused on sensitive areas
    /// (finance, recovery, habit reduction, wellness, sleep). Those get supportive progress only.
    public static func isAllowed(for circle: Circle) -> Bool {
        !circle.focusCategories.contains(where: \.isSensitiveByDefault)
    }

    public static func isActive(for circle: Circle) -> Bool {
        (circle.leaderboardEnabled ?? false) && isAllowed(for: circle)
    }

    public struct Input: Sendable {
        public let userID: UserID
        public let goals: [(category: GoalCategory, snapshot: ProgressSnapshot)]
        /// Internal: callers outside the module go through `init(userID:ranked:)` so `SharingPolicy` is applied.
        init(userID: UserID, goals: [(category: GoalCategory, snapshot: ProgressSnapshot)]) {
            self.userID = userID
            self.goals = goals
        }

        /// Only the goals `SharingPolicy` lets into a ranking are kept: nothing automatic and
        /// private, personal-only or collective-only reaches a board.
        public init(userID: UserID, ranked goals: [(goal: Goal, snapshot: ProgressSnapshot)]) {
            self.userID = userID
            self.goals = goals.filter { SharingPolicy.mayContribute($0.goal, to: .individualRanking) }
                .map { ($0.goal.category, $0.snapshot) }
        }
    }

    /// Sensitive goals never count, even in an eligible circle. Members with nothing countable are left out
    /// rather than shown at the bottom.
    public static func rank(_ inputs: [Input]) -> [LeaderboardEntry] {
        let scored: [(UserID, Double, Int, Int)] = inputs.compactMap { input in
            let counted = input.goals.filter { !$0.category.isSensitiveByDefault }
            guard !counted.isEmpty else { return nil }
            let score = counted.reduce(0) { $0 + $1.snapshot.completionFraction } / Double(counted.count)
            return (input.userID, score, counted.filter(\.snapshot.isComplete).count, counted.count)
        }
        .sorted { ($0.1, $1.0.rawValue.uuidString) > ($1.1, $0.0.rawValue.uuidString) }
        var entries: [LeaderboardEntry] = []
        var rank = 0
        var previous: Double?
        for (index, item) in scored.enumerated() {
            if previous == nil || abs(previous! - item.1) > 0.0001 {
                rank = index + 1
            }
            previous = item.1
            entries.append(LeaderboardEntry(userID: item.0, score: item.1, completedGoals: item.2, countedGoals: item.3, rank: rank))
        }
        return entries
    }
}
