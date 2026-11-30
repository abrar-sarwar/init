import InItCore
import InItFixtures
import InItPersistence
import Testing

@Suite("Goal cache")
struct GoalCacheTests {
    @Test("In-memory cache stores, scopes by owner, and clears")
    func inMemory() async throws {
        let cache = InMemoryGoalCache()
        try await cache.store(DevelopmentFixtures.goals)
        let mine = try await cache.cachedGoals(ownedBy: DevelopmentFixtures.currentUserID)
        #expect(mine.count == DevelopmentFixtures.goals.count)
        #expect(try await cache.cachedGoals(ownedBy: UserID()).isEmpty)

        var updated = DevelopmentFixtures.runGoal
        updated.title = "Run 4 times a week"
        try await cache.store([updated])
        #expect(try await cache.cachedGoals(ownedBy: DevelopmentFixtures.currentUserID).first { $0.id == updated.id }?
            .title == "Run 4 times a week")

        try await cache.removeAll()
        #expect(try await cache.cachedGoals(ownedBy: DevelopmentFixtures.currentUserID).isEmpty)
    }
}
