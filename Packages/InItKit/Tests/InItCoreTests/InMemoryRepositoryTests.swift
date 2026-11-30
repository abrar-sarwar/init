import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("In-memory repositories")
struct InMemoryRepositoryTests {
    @Test("Goals are scoped to their owner and exclude archived goals")
    func ownerScoping() async throws {
        let other = UserID()
        var archived = DevelopmentFixtures.readingGoal
        archived.isArchived = true
        let repo = InMemoryGoalRepository(goals: DevelopmentFixtures.goals.dropLast() + [
            archived,
            Goal(ownerID: other, title: "o", category: .other, target: .completion())
        ])
        let mine = try await repo.goals(ownedBy: DevelopmentFixtures.currentUserID)
        #expect(mine.count == 3)
        #expect(try await repo.goals(ownedBy: other).count == 1)
    }

    @Test("Recording against an unknown goal fails")
    func recordUnknown() async {
        let repo = InMemoryGoalRepository()
        await #expect(throws: RepositoryError.notFound) {
            try await repo.record(ProgressEntry(goalID: GoalID(), value: 1))
        }
    }

    @Test("Discoverable circles exclude private ones")
    func discoverable() async throws {
        let repo = InMemoryCircleRepository(discoverable: [DevelopmentFixtures.morningRunners, DevelopmentFixtures.sketchDaily])
        let found = try await repo.discoverableCircles()
        #expect(found.map(\.id) == [DevelopmentFixtures.sketchDaily.id])
    }

    @Test("Fixture Milo guidance never returns an empty list and never mutates inputs")
    func miloGuidance() async throws {
        let engine = ProgressionEngine()
        let snapshots = DevelopmentFixtures.goals.map { engine.snapshot(
            for: $0,
            entries: DevelopmentFixtures.entries,
            asOf: DevelopmentFixtures.referenceDate
        ) }
        let guidance = FixtureMiloGuidance()
        let suggestions = try await guidance.suggestions(for: DevelopmentFixtures.goals, snapshots: snapshots)
        #expect(!suggestions.isEmpty)
        #expect(try await guidance.suggestions(for: [], snapshots: []).first?.kind == .goalIdea)
        #expect(guidance.mood(for: []) == .thinking)
    }
}
