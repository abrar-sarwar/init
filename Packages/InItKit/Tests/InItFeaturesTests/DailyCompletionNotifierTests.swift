import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing
@testable import InItFeatures

/// "All done for today" (`DailyCompletionNotifier`): said once, when the last of two or more daily commitments
/// is finished.
@MainActor
@Suite("All done for today", .serialized)
struct DailyCompletionNotifierTests {
    private final class FixedClock: DateProviding, @unchecked Sendable {
        let date: Date
        init(_ date: Date) {
            self.date = date
        }

        func now() -> Date {
            date
        }
    }

    private static let sleep: @Sendable (Duration) async throws -> Void = { duration in
        if duration == InAppNotificationPresenter.gap {
            return
        }
        try await Task.sleep(for: .seconds(3600))
    }

    private struct World {
        let deps: AppDependencies
        let goals: [Goal]
        let presenter: InAppNotificationPresenter
    }

    private func world(dailyGoals: Int) async throws -> World {
        var deps = AppDependencies.preview
        deps.currentUserID = UserID()
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("all-done-\(UUID().uuidString)"))
        let local = LocalGoalRepository(store: store)
        deps.goals = local
        deps.goalMaintenance = local
        deps.completions = LocalCompletionRepository(store: store)
        // Midday, so the day is the same in every time zone the test might run in.
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        deps.dateProvider = FixedClock(noon)
        deps.engine = ProgressionEngine(calendar: .current)
        deps.tracking = TrackingServices(providers: [])
        deps.reminders = nil
        deps.notificationBook = InMemoryNotificationBookStore()
        var goals: [Goal] = []
        for index in 0 ..< dailyGoals {
            let goal = Goal(
                ownerID: deps.currentUserID, title: "Daily \(index)", category: .wellness, target: .completion(cadence: .daily),
                createdAt: noon.addingTimeInterval(-86_400 * 3)
            )
            try await deps.goals.save(goal)
            goals.append(goal)
        }
        let presenter = InAppNotificationPresenter(dependencies: deps, isFocusing: { false }, sleep: Self.sleep)
        NotificationEventBridge.shared.attach(presenter, userID: deps.currentUserID) { _ in }
        return World(deps: deps, goals: goals, presenter: presenter)
    }

    private func allDoneCount(_ w: World) async -> Int {
        await w.deps.notificationBook.book(for: w.deps.currentUserID).items
            .count { $0.dedupeKey.hasPrefix("all-done|\(w.deps.currentUserID)|") }
    }

    @Test("Said when the last daily commitment is done, not before")
    func saidWhenLastIsDone() async throws {
        let w = try await world(dailyGoals: 2)
        defer { NotificationEventBridge.shared.detach(w.presenter) }
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(await today.quickCheckIn(w.goals[0]))
        #expect(await allDoneCount(w) == 0, "one of two is not all")
        #expect(await today.quickCheckIn(w.goals[1]))
        #expect(await allDoneCount(w) == 1, "both done: said once")
    }

    /// How often a plain load re-checks is pinned by `PerformanceBudgetTests.todayLoadBudget`, which caught it.
    @Test("Loads after that say nothing again")
    func saidOnce() async throws {
        let w = try await world(dailyGoals: 2)
        defer { NotificationEventBridge.shared.detach(w.presenter) }
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(await today.quickCheckIn(w.goals[0]))
        #expect(await today.quickCheckIn(w.goals[1]))
        await today.load()
        await today.load()
        #expect(await allDoneCount(w) == 1)
    }

    @Test("One daily commitment gets its own celebration, not this one")
    func notForASingleGoal() async throws {
        let w = try await world(dailyGoals: 1)
        defer { NotificationEventBridge.shared.detach(w.presenter) }
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(await today.quickCheckIn(w.goals[0]))
        #expect(await allDoneCount(w) == 0)
    }
}
