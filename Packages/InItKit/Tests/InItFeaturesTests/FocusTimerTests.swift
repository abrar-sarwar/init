import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

private final class MemoryTimerStore: FocusTimerStoring, @unchecked Sendable {
    var states: [GoalID: FocusTimerState] = [:]
    func load(goalID: GoalID) -> FocusTimerState? {
        states[goalID]
    }

    func save(_ state: FocusTimerState?, goalID: GoalID) {
        states[goalID] = state
    }
}

@Suite("Focus timer")
@MainActor
struct FocusTimerTests {
    @Test("Counts only running time across pause and relaunch, then logs a device-timed entry")
    func accounting() async throws {
        let deps = AppDependencies.preview
        let goal = DevelopmentFixtures.spanishGoal
        let store = MemoryTimerStore()
        var current = DevelopmentFixtures.referenceDate
        let viewModel = FocusTimerViewModel(goal: goal, dependencies: deps, store: store, clock: { current })
        viewModel.start()
        current += 300
        viewModel.pause()
        current += 1000 // paused time doesn't count
        viewModel.start()
        current += 120

        // "Relaunch": a new view model picks the session up from the store.
        let relaunched = FocusTimerViewModel(goal: goal, dependencies: deps, store: store, clock: { current })
        #expect(relaunched.isRunning)
        #expect(Int(relaunched.elapsed) == 420)
        let before = try await deps.goals.entries(for: goal.id).count
        await relaunched.finish()
        let entries = try await deps.goals.entries(for: goal.id)
        #expect(entries.count == before + 1)
        let entry = try #require(relaunched.savedEntry)
        #expect(entry.value == 420)
        #expect(entry.source == .timer)
        #expect(entry.evidence == .deviceCorroborated)
        #expect(store.states[goal.id] == nil, "session cleared after logging")
    }

    @Test("Short sessions aren't logged and forgotten timers are capped")
    func limits() async {
        let deps = AppDependencies.preview
        let goal = DevelopmentFixtures.spanishGoal
        var current = DevelopmentFixtures.referenceDate
        let viewModel = FocusTimerViewModel(goal: goal, dependencies: deps, store: MemoryTimerStore(), clock: { current })
        viewModel.start()
        current += 20
        await viewModel.finish()
        #expect(viewModel.savedEntry == nil)
        #expect(viewModel.errorMessage != nil)
        current += 20 * 3600
        viewModel.tick()
        #expect(viewModel.elapsed == FocusTimerViewModel.maximumSeconds)
    }
}
