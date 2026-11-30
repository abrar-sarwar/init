import Foundation
import InItCore

/// Local cache of the user's goals so the app opens instantly and works offline.
/// The cache is a convenience, never the source of truth; the backend is.
public protocol GoalCache: Sendable {
    func cachedGoals(ownedBy userID: UserID) async throws -> [Goal]
    func store(_ goals: [Goal]) async throws
    func removeAll() async throws
}

/// Simple in-memory cache for tests, previews and platforms without SwiftData.
public actor InMemoryGoalCache: GoalCache {
    private var goals: [GoalID: Goal] = [:]

    public init() {}

    public func cachedGoals(ownedBy userID: UserID) async throws -> [Goal] {
        goals.values.filter { $0.ownerID == userID }.sorted { $0.createdAt < $1.createdAt }
    }

    public func store(_ goals: [Goal]) async throws {
        for goal in goals {
            self.goals[goal.id] = goal
        }
    }

    public func removeAll() async throws {
        goals.removeAll()
    }
}
