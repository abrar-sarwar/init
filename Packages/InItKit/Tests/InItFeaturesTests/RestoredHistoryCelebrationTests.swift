import Foundation
import InItCore
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

private actor Inbox: ReminderScheduling {
    private(set) var announced: [CompletionAnnouncement] = []
    func authorization() async -> ReminderAuthorization {
        .authorized
    }

    func requestAuthorization() async -> ReminderAuthorization {
        .authorized
    }

    func activate(for _: UserID?) async {}
    func replace(_: [PlannedReminder], for _: GoalID, ownerID _: UserID) async {}
    func announce(_ announcement: CompletionAnnouncement, ownerID _: UserID) async {
        announced.append(announcement)
    }
}

private final class Clock: DateProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ date: Date) {
        current = date
    }

    func now() -> Date {
        lock.withLock { current }
    }

    func set(_ date: Date) {
        lock.withLock { current = date }
    }
}

/// Friends beta: goal sync restores a person's history onto a new or reinstalled phone. The restored completions
/// happened in the past, possibly celebrated on the old phone. The missing-celebration investigation (1.2) also
/// covers the opposite failure: a burst of stale celebrations and notifications after a restore.
@Suite("Celebrations after a restore (goal sync)")
@MainActor
struct RestoredHistoryCelebrationTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    /// Monday 30 November 2026 UTC, plus days and hours.
    private func at(_ day: Int, _ hour: Double = 12) -> Date {
        Date(timeIntervalSince1970: 1_795_996_800).addingTimeInterval(Double(day) * 86_400 + hour * 3600)
    }

    private struct World {
        var deps: AppDependencies
        let inbox: Inbox
        let clock: Clock
        let goals: LocalGoalRepository
    }

    private func world(at date: Date) -> World {
        let clock = Clock(date)
        let inbox = Inbox()
        var deps = AppDependencies.preview
        deps.currentUserID = UserID()
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString)"))
        let goals = LocalGoalRepository(store: store)
        deps.goals = goals
        deps.goalMaintenance = goals
        deps.completions = LocalCompletionRepository(store: store)
        deps.dateProvider = clock
        deps.engine = ProgressionEngine(calendar: Self.calendar)
        deps.tracking = TrackingServices(providers: [])
        deps.reminders = inbox
        deps.activity = nil
        deps.miloReactions = MiloReactionFeed()
        return World(deps: deps, inbox: inbox, clock: clock, goals: goals)
    }

    /// What the sync engine's merge does on a fresh phone: goal and past check-ins appear without any tap here.
    private func restore(_ w: World, days: [Int], hour: Double = 8) async throws -> Goal {
        let goal = Goal(
            ownerID: w.deps.currentUserID, title: "Stretch", category: .wellness,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: at(-30)
        )
        var entries: [ProgressEntry] = []
        for day in days {
            entries.append(ProgressEntry(goalID: goal.id, value: 1, recordedAt: at(day, hour), source: .manual))
        }
        await w.goals.mergeRemote(
            GoalBackupSnapshot(goals: [goal], entries: entries), owner: w.deps.currentUserID, pendingGoals: [], pendingEntries: []
        )
        return goal
    }

    @Test("restored history older than the celebration window is recorded quietly")
    func pastDaysAreQuiet() async throws {
        let w = world(at: at(0, 9))
        let goal = try await restore(w, days: Array(-20 ... -3))
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(await w.inbox.announced.isEmpty, "no notifications about old days")
        #expect(today.reaction?.flourish != .confetti, "no confetti for history")
        #expect(await w.deps.completions.completions(for: goal.id).count == 18, "history still counts")
    }

    @Test("a restore with recent days celebrates once, and later opens don't replay older days")
    func recentDaysCelebrateOnce() async throws {
        let w = world(at: at(0, 9))
        _ = try await restore(w, days: Array(-20 ... -1))
        var confetti = 0
        for _ in 0 ..< 4 {
            let today = TodayViewModel(dependencies: w.deps)
            await today.load()
            if today.reaction?.flourish == .confetti {
                confetti += 1
            }
        }
        #expect(confetti <= 1, "at most one celebration across four opens, got \(confetti)")
        #expect(await w.inbox.announced.isEmpty)
    }

    @Test("today's check-in made on the other phone shows as done here, without a second notification burst")
    func todayFromOtherPhone() async throws {
        let w = world(at: at(0, 9))
        let goal = try await restore(w, days: [-2, -1, 0])
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        #expect(await w.deps.completions.completions(for: goal.id).count == 3)
        #expect(await w.inbox.announced.count <= 1, "at most today's, never the history")
        let again = TodayViewModel(dependencies: w.deps)
        await again.load()
        #expect(await w.inbox.announced.count <= 1, "a second open changes nothing")
        #expect(again.reaction?.flourish != .confetti)
    }

    @Test("after a restore, the next real check-in still celebrates (nothing marks the new day as already done)")
    func nextCheckInStillCelebrates() async throws {
        let w = world(at: at(0, 9))
        let goal = try await restore(w, days: Array(-10 ... -1))
        await TodayViewModel(dependencies: w.deps).load()
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        _ = await today.quickCheckIn(goal)
        #expect(await w.deps.completions.completions(for: goal.id).count == 11)
        #expect(today.reaction?.flourish == .confetti, "today's check-in is celebrated")
    }

    @Test("the timed shared refresh never settles periods or celebrates; only a real load does")
    func sharedRefreshIsQuiet() async throws {
        let w = world(at: at(0, 9))
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        let goal = try await restore(w, days: [-1, 0])
        await today.refreshShared()
        #expect(await w.deps.completions.completions(for: goal.id).isEmpty, "nothing settled by the timer")
        #expect(today.reaction?.flourish != .confetti)
        await today.load()
        #expect(await w.deps.completions.completions(for: goal.id).count == 2, "the next load settles both days")
    }
}
