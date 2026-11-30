import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("Step sync")
struct StepSyncTests {
    private func stepGoal(owner: UserID, tracking: TrackingPreference = .automaticWhenAuthorized, unit: String = "steps") -> Goal {
        Goal(
            ownerID: owner,
            title: "Walk 8,000 steps",
            category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: unit), value: 8000, cadence: .daily),
            tracking: tracking
        )
    }

    @Test("Nothing is read until the user asks, and only step goals with automatic tracking are filled")
    func gating() async throws {
        let owner = UserID()
        let auto = stepGoal(owner: owner), manual = stepGoal(owner: owner, tracking: .manual), pages = stepGoal(owner: owner, unit: "pages")
        let goals = InMemoryGoalRepository(goals: [auto, manual, pages])
        let provider = FakeStepProvider(steps: 5000)
        let sync = StepSync(tracking: provider, goals: goals)
        #expect(await sync.sync(userID: owner, now: Date()) == 0)
        #expect(try await goals.entries(for: auto.id).isEmpty)
        try await provider.requestAccess()
        #expect(await sync.sync(userID: owner, now: Date()) == 1)
        #expect(try await goals.entries(for: manual.id).isEmpty)
        #expect(try await goals.entries(for: pages.id).isEmpty)
        let entry = try #require(try await goals.entries(for: auto.id).first)
        #expect(entry.source == .healthKit)
        #expect(entry.evidence == .deviceCorroborated)
    }

    @Test("Re-syncing replaces today's entry instead of double counting; a new day gets a new entry")
    func idempotent() async throws {
        let owner = UserID()
        let goal = stepGoal(owner: owner)
        let goals = InMemoryGoalRepository(goals: [goal])
        let provider = FakeStepProvider(access: .requested, steps: 3000)
        let sync = StepSync(tracking: provider, goals: goals)
        let now = Date()
        await sync.sync(userID: owner, now: now)
        await provider.setSteps(7500)
        await sync.sync(userID: owner, now: now.addingTimeInterval(60))
        let today = try await goals.entries(for: goal.id)
        #expect(today.count == 1)
        #expect(today.first?.value == 7500)
        let dayStart = Calendar.current.startOfDay(for: now)
        #expect(StepGoal.entryID(goalID: goal.id, dayStart: dayStart) != StepGoal.entryID(
            goalID: goal.id,
            dayStart: dayStart.addingTimeInterval(86_400)
        ))
        #expect(StepGoal.entryID(goalID: goal.id, dayStart: dayStart) != StepGoal.entryID(goalID: GoalID(), dayStart: dayStart))
    }
}
