import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing
@testable import InItFeatures

// Phase 11 (performance): what one screen open costs in repository and Apple Health calls. Counts are
// deterministic, unlike wall-clock time on a busy machine, so the budgets below pin counts.

/// Counts every call into the goal store, then forwards it.
actor CountingGoalRepository: GoalRepository {
    struct Counts: Sendable, Equatable {
        var goalsOwned = 0
        var goal = 0
        var save = 0
        var entries = 0
        var record = 0
        /// Batch writes (`record(contentsOf:)`), each one write however many entries it carries.
        var recordBatch = 0
        var total: Int {
            goalsOwned + goal + save + entries + record + recordBatch
        }
    }

    private let base: any GoalRepository
    private(set) var counts = Counts()

    init(_ base: any GoalRepository) {
        self.base = base
    }

    func reset() {
        counts = Counts()
    }

    func goals(ownedBy userID: UserID) async throws -> [Goal] {
        counts.goalsOwned += 1
        return try await base.goals(ownedBy: userID)
    }

    func goal(id: GoalID) async throws -> Goal {
        counts.goal += 1
        return try await base.goal(id: id)
    }

    func save(_ goal: Goal) async throws {
        counts.save += 1
        try await base.save(goal)
    }

    func entries(for goalID: GoalID) async throws -> [ProgressEntry] {
        counts.entries += 1
        return try await base.entries(for: goalID)
    }

    func record(_ entry: ProgressEntry) async throws {
        counts.record += 1
        try await base.record(entry)
    }

    func record(contentsOf entries: [ProgressEntry]) async throws {
        counts.recordBatch += 1
        try await base.record(contentsOf: entries)
    }
}

/// Counts reads of completion records.
actor CountingCompletionRepository: CompletionRepository {
    private let base: any CompletionRepository
    private(set) var reads = 0
    private(set) var writes = 0

    init(_ base: any CompletionRepository) {
        self.base = base
    }

    func reset() {
        reads = 0
        writes = 0
    }

    func completions(for goalID: GoalID) async -> [PeriodCompletion] {
        reads += 1
        return await base.completions(for: goalID)
    }

    @discardableResult
    func record(_ completions: [PeriodCompletion]) async -> [PeriodCompletion] {
        writes += 1
        return await base.record(completions)
    }
}

/// Counts reads of the circles a person is in (each one a server request with a backend).
actor CountingCircles: CircleRepository {
    private let base: any CircleRepository
    private(set) var calls = 0

    init(_ base: any CircleRepository) {
        self.base = base
    }

    func circles(containing userID: UserID) async throws -> [InItCore.Circle] {
        calls += 1
        return try await base.circles(containing: userID)
    }

    func discoverableCircles() async throws -> [InItCore.Circle] {
        calls += 1
        return try await base.discoverableCircles()
    }
}

/// Apple Health as a script: a year of daily step totals, and a count of every question asked of it.
actor CountingHealth: AppleHealthAuthorizing {
    struct Counts: Sendable, Equatable {
        var availability = 0
        var authorization = 0
        var events = 0
        var total: Int {
            availability + authorization + events
        }
    }

    nonisolated let sourceIDs: [TrackingSourceID] = [.healthSteps]
    nonisolated let isFixture = false
    private var days: [TrackingEvent] = []
    private(set) var counts = Counts()

    func reset() {
        counts = Counts()
    }

    func steps(_ amount: Double, dayStart: Date, calendar: Calendar) {
        let key = TrackingEvent.dayDedupKey(dayStart: dayStart, calendar: calendar)
        days.append(TrackingEvent(
            id: StableID.uuid("steps|\(key)"), sourceID: .healthSteps, dedupKey: key, measurement: amount, unit: .steps,
            timestamp: dayStart.addingTimeInterval(12 * 3600), periodStart: dayStart, periodEnd: dayStart.addingTimeInterval(86_400),
            evidence: .deviceCorroborated
        ))
    }

    func healthAuthorizationStatus() async -> TrackingAuthorization {
        .requested
    }

    func requestHealthAuthorization() async -> TrackingAuthorization {
        .requested
    }

    func availability(for _: TrackingSourceID) async -> TrackingAvailability {
        counts.availability += 1
        return .available
    }

    func authorization(for _: TrackingSourceID) async -> TrackingAuthorization {
        counts.authorization += 1
        return .requested
    }

    func requestAuthorization(for _: TrackingSourceID) async -> TrackingAuthorization {
        .requested
    }

    func events(for source: TrackingSourceID, since _: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        counts.events += 1
        return TrackingBatch(events: source == .healthSteps ? days : [], anchor: TrackingAnchor(lastSync: now))
    }
}

final class PerfClock: DateProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date) {
        current = date
    }

    func now() -> Date {
        lock.withLock { current }
    }

    func advance(_ seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

@Suite("Performance budgets: calls per screen open", .serialized)
@MainActor
struct PerformanceBudgetTests {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    /// Monday 30 November 2026 UTC, 18:00.
    static let now = Date(timeIntervalSince1970: 1_795_996_800 + 18 * 3600)

    struct World {
        var deps: AppDependencies
        let goals: CountingGoalRepository
        let completions: CountingCompletionRepository
        let health: CountingHealth
        let clock: PerfClock
        let owned: [Goal]

        func reset() async {
            await goals.reset()
            await completions.reset()
            await health.reset()
        }
    }

    /// Twelve goals in four shapes (daily yes/no, five sessions a week, daily minutes, Apple Health steps). Each
    /// hand-logged goal has two entries a day for `days` days, and Health has a step total for each of those days.
    /// `unimportedDays`: the most recent days Health has that were never imported (the app wasn't opened).
    static func world(days: Int = 365, unimportedDays: Int = 0) async throws -> World {
        let clock = PerfClock(now)
        let health = CountingHealth()
        var deps = AppDependencies.preview
        deps.currentUserID = UserID()
        let store = LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("perf-\(UUID().uuidString)"))
        let local = LocalGoalRepository(store: store)
        let goals = CountingGoalRepository(local)
        let completions = CountingCompletionRepository(LocalCompletionRepository(store: store))
        deps.goals = goals
        deps.goalMaintenance = local
        deps.completions = completions
        deps.dateProvider = clock
        deps.engine = ProgressionEngine(calendar: calendar)
        deps.tracking = TrackingServices(providers: [health])
        deps.activity = nil
        deps.reminders = nil
        deps.miloReactions = MiloReactionFeed()
        let start = now.addingTimeInterval(-Double(days) * 86_400)
        let owner = deps.currentUserID
        var owned: [Goal] = []
        var entries: [ProgressEntry] = []
        for index in 0 ..< 12 {
            let shape = index % 4
            let target: GoalTarget = switch shape {
            case 0: GoalTarget(metric: .completion, value: 1, cadence: .daily)
            case 1: GoalTarget(metric: .count(unitLabel: "sessions"), value: 5, cadence: .weekly)
            case 2: GoalTarget(metric: .quantity(unitLabel: "minutes"), value: 30, cadence: .daily)
            default: GoalTarget(metric: .quantity(unitLabel: "steps"), value: 10_000, cadence: .daily)
            }
            let goal = Goal(
                ownerID: owner, title: "Goal \(index)", category: .fitness, target: target,
                tracking: shape == 3 ? .automaticWhenAuthorized : .manual, trackingSource: shape == 3 ? .healthSteps : nil,
                createdAt: start
            )
            owned.append(goal)
            guard shape != 3 else { continue }
            for day in 0 ..< days {
                for slot in 0 ..< 2
                    where start.addingTimeInterval(Double(day) * 86_400 + Double(8 + slot * 6) * 3600) < calendar.startOfDay(for: now) {
                    entries.append(ProgressEntry(
                        goalID: goal.id, value: shape == 2 ? 20 : 1,
                        recordedAt: start.addingTimeInterval(Double(day) * 86_400 + Double(8 + slot * 6) * 3600)
                    ))
                }
            }
        }
        for day in 0 ... days {
            await health.steps(
                Double(6000 + (day % 7) * 1000),
                dayStart: calendar.startOfDay(for: start.addingTimeInterval(Double(day) * 86_400)),
                calendar: calendar
            )
        }
        // What earlier syncs already imported, with the ids the importer gives them.
        let events = try await health.events(for: .healthSteps, since: nil, now: now).events
        let imported = calendar.startOfDay(for: now).addingTimeInterval(-Double(unimportedDays) * 86_400)
        for goal in owned where goal.trackingSource == .healthSteps {
            entries += TrackingImporter.entries(from: events.filter { $0.periodStart < imported }, for: goal, now: now, calendar: calendar)
        }
        await health.reset()
        await local.seedIfEmpty(goals: owned, entries: entries)
        return World(deps: deps, goals: goals, completions: completions, health: health, clock: clock, owned: owned)
    }

    struct Sample: Sendable {
        var goals: CountingGoalRepository.Counts
        var completionReads: Int
        var health: CountingHealth.Counts
        var milliseconds: Double
        /// CPU time the whole test process spent (user + system). Unlike wall time it doesn't grow when other
        /// processes crowd the machine. The suite is serialized so nothing else of ours runs meanwhile.
        var cpuMilliseconds: Double
    }

    static func processCPUMilliseconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func ms(_ time: timeval) -> Double {
            Double(time.tv_sec) * 1000 + Double(time.tv_usec) / 1000
        }
        return ms(usage.ru_utime) + ms(usage.ru_stime)
    }

    static func sample(_ w: World, _ work: () async throws -> Void) async rethrows -> Sample {
        await w.reset()
        let clock = ContinuousClock()
        let cpu = processCPUMilliseconds()
        let started = clock.now
        try await work()
        let elapsed = clock.now - started
        let cpuUsed = processCPUMilliseconds() - cpu
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        return await Sample(
            goals: w.goals.counts, completionReads: w.completions.reads, health: w.health.counts, milliseconds: ms, cpuMilliseconds: cpuUsed
        )
    }

    static func report(_ name: String, _ samples: [Sample]) {
        let times = samples.map(\.milliseconds).sorted()
        let median = times[times.count / 2]
        let cpu = samples.map(\.cpuMilliseconds).sorted()
        let first = samples[0]
        print(
            "PERF \(name): goals=\(first.goals.goalsOwned) goal=\(first.goals.goal) entries=\(first.goals.entries) "
                + "record=\(first.goals.record) recordBatch=\(first.goals.recordBatch) save=\(first.goals.save) completionReads=\(first.completionReads) "
                + "health(avail=\(first.health.availability) auth=\(first.health.authorization) events=\(first.health.events)) "
                + "cpu median=\(String(format: "%.1f", cpu[cpu.count / 2])) min=\(String(format: "%.1f", cpu.first!)) max=\(String(format: "%.1f", cpu.last!)) "
                + "wall median=\(String(format: "%.1f", median)) min=\(String(format: "%.1f", times.first!)) max=\(String(format: "%.1f", times.last!)) n=\(times.count)"
        )
    }

    // MARK: Budgets

    @Test("Days of Health readings are written once per goal, not once per day")
    func importWritesOncePerGoal() async throws {
        let w = try await Self.world(days: 60, unimportedDays: 14)
        let today = TodayViewModel(dependencies: w.deps)
        let sample = await Self.sample(w) { await today.load() }
        // Three step goals, each with 14 days and today waiting: three batch writes and no single ones.
        #expect(sample.goals.record == 0)
        #expect(sample.goals.recordBatch == 3)
        for goal in w.owned where goal.trackingSource == .healthSteps {
            #expect(try await w.goals.entries(for: goal.id).count == 61, "every day imported, once")
        }
        // Nothing new: nothing written.
        w.clock.advance(600)
        let again = await Self.sample(w) { await today.load() }
        #expect(again.goals.record == 0 && again.goals.recordBatch == 0)
    }

    @Test("Today's load reads goals, entries and Apple Health a bounded number of times")
    func todayLoadBudget() async throws {
        let w = try await Self.world(days: 30)
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        w.clock.advance(600)
        let sample = await Self.sample(w) { await today.load() }
        // Measured in Phase 11 with these twelve goals (three of them on Apple Health steps). Raise a budget only with
        // a reason: a new reader of every goal's entries, or a second Health read per load, shows up here first.
        #expect(sample.goals.goalsOwned <= Self.goalListReadsPerLoad)
        #expect(sample.goals.entries <= Self.entryReadsPerLoad)
        #expect(sample.goals.record == 0 && sample.goals.recordBatch == 0, "nothing new to import")
        #expect(sample.health.events <= 1, "one read of the one source the goals use")
        #expect(sample.health.availability + sample.health.authorization <= Self.healthStatusChecksPerLoad)
    }

    @Test("Loads asked for while one runs share one more pass")
    func overlappingLoadsCoalesce() async throws {
        let w = try await Self.world(days: 7)
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        let before = today.loadCount
        async let first: Void = today.load()
        async let second: Void = today.load()
        async let third: Void = today.load()
        async let fourth: Void = today.load()
        _ = await (first, second, third, fourth)
        // The first runs; the three that arrived while it ran share one pass after it.
        #expect(today.loadCount - before == 2)
        // A load asked for after a write, while an older one is still running, still sees it.
        let added = Goal(
            ownerID: w.deps.currentUserID, title: "Added mid-load", category: .wellness,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: w.clock.now()
        )
        async let busy: Void = today.load()
        try await w.deps.goals.save(added)
        async let after: Void = today.load()
        _ = await (busy, after)
        #expect(today.items.contains { $0.goal.id == added.id })
    }

    @Test("Friends' progress isn't refreshed on a timer while Today is behind another tab")
    func sharedRefreshOnlyInFront() async throws {
        var w = try await Self.world(days: 7)
        let circles = CountingCircles(w.deps.circles)
        w.deps.circles = circles
        let today = TodayViewModel(dependencies: w.deps)
        await today.load()
        let afterLoad = await circles.calls
        today.isInFront = false
        await today.refreshShared()
        #expect(await circles.calls == afterLoad)
        today.isInFront = true
        await today.refreshShared()
        #expect(await circles.calls > afterLoad)
    }

    /// Phase 11 budgets for one Today load of the twelve-goal world (docs/STABILIZATION_REPORT.md, Phase 11): what
    /// was measured, not a target. Entries: four reads per goal plus one per Health-tracked goal for the import.
    static let goalListReadsPerLoad = 8
    static let entryReadsPerLoad = 51
    static let healthStatusChecksPerLoad = 8

    // MARK: Probes (numbers for the report; they assert nothing)

    @Test("Probe")
    func probe() async throws {
        let runs = 5
        var first: [Sample] = []
        var warm: [Sample] = []
        var checkIn: [Sample] = []
        var detail: [Sample] = []
        for _ in 0 ..< runs {
            let w = try await Self.world()
            let today = TodayViewModel(dependencies: w.deps)
            try await first.append(Self.sample(w) { await today.load() })
            w.clock.advance(600)
            try await warm.append(Self.sample(w) { await today.load() })
            let manual = w.owned[0]
            w.clock.advance(60)
            try await checkIn.append(Self.sample(w) { _ = await today.quickCheckIn(manual) })
            let model = GoalDetailViewModel(goal: w.owned[1], dependencies: w.deps)
            try await detail.append(Self.sample(w) { await model.load() })
        }
        Self.report("today.first", first)
        Self.report("today.reload", warm)
        Self.report("today.checkIn", checkIn)
        Self.report("goal.detail", detail)
        var away: [Sample] = []
        for _ in 0 ..< runs {
            let w = try await Self.world(unimportedDays: 14)
            let today = TodayViewModel(dependencies: w.deps)
            try await away.append(Self.sample(w) { await today.load() })
        }
        Self.report("today.firstAfter14DaysAway", away)
    }

    @Test("Probe: where Today's load goes")
    func breakdown() async throws {
        var rows: [String: [Sample]] = [:]
        for _ in 0 ..< 5 {
            let w = try await Self.world()
            let today = TodayViewModel(dependencies: w.deps)
            await today.load()
            w.clock.advance(600)
            let d = w.deps
            try await rows["achievements", default: []].append(Self.sample(w) { _ = await AchievementCenter(dependencies: d).refresh() })
            try await rows["rewards", default: []].append(Self.sample(w) { _ = await RewardCenter(dependencies: d).refresh() })
            try await rows["tracking.sync", default: []].append(Self.sample(w) {
                await TrackingCoordinator(dependencies: d).sync(alsoReading: [], skipIfSyncedWithin: 120, sendingGroupDays: false)
            })
            let goals = try await d.goals.goals(ownedBy: d.currentUserID)
            try await rows["settle.all", default: []].append(Self.sample(w) {
                for goal in goals {
                    _ = await CommitmentService(dependencies: d).settle(goal, announce: true)
                }
            })
            try await rows["engine.snapshots", default: []].append(Self.sample(w) {
                for goal in goals {
                    let entries = try await d.goals.entries(for: goal.id)
                    _ = d.engine.snapshot(for: goal, entries: entries, asOf: w.clock.now())
                    _ = CommitmentService(dependencies: d).calendar.status(for: goal, entries: entries, asOf: w.clock.now())
                }
            })
            var byGoal: [GoalID: [ProgressEntry]] = [:]
            for goal in goals {
                byGoal[goal.id] = try await d.goals.entries(for: goal.id)
            }
            try await rows["engine.snapshot.only", default: []].append(Self.sample(w) {
                for goal in goals {
                    _ = d.engine.snapshot(for: goal, entries: byGoal[goal.id] ?? [], asOf: w.clock.now())
                }
            })
            try await rows["calendar.status.only", default: []].append(Self.sample(w) {
                for goal in goals {
                    _ = CommitmentService(dependencies: d).calendar.status(for: goal, entries: byGoal[goal.id] ?? [], asOf: w.clock.now())
                }
            })
            try await rows["calendar.qualifying.only", default: []].append(Self.sample(w) {
                for goal in goals {
                    _ = d.engine.commitments.qualifying(byGoal[goal.id] ?? [], for: goal, asOf: w.clock.now())
                }
            })
            try await rows["entries.only", default: []].append(Self.sample(w) {
                for goal in goals {
                    _ = try await d.goals.entries(for: goal.id)
                }
            })
            try await rows["today.load", default: []].append(Self.sample(w) { await today.load() })
        }
        for (name, samples) in rows.sorted(by: { $0.key < $1.key }) {
            Self.report("part." + name, samples)
        }
    }
}
