import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

private func zoneCalendar(_ id: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: id)!
    return calendar
}

private let newYork = zoneCalendar("America/New_York")
private let losAngeles = zoneCalendar("America/Los_Angeles")

private func dayEvent(
    _ calendar: Calendar, y: Int, m: Int, d: Int, key: String, value: Double = 8000, source: TrackingSourceID = .healthSteps
) -> TrackingEvent {
    let start = calendar.date(from: DateComponents(year: y, month: m, day: d))!
    let end = calendar.date(byAdding: .day, value: 1, to: start)!
    return TrackingEvent(
        sourceID: source, dedupKey: key, measurement: value, unit: .steps, timestamp: start, periodStart: start, periodEnd: end,
        evidence: .deviceCorroborated
    )
}

private func epochKey(_ event: TrackingEvent) -> String {
    "day-\(Int(event.periodStart.timeIntervalSince1970))"
}

@Suite("Review batch 1: time-zone dedup keys, pruning, one-write sync")
struct ReviewBatchStoreTests {
    @Test("The same calendar day read in two time zones has one key")
    func keyIsTheCalendarDay() {
        let a = dayEvent(newYork, y: 2026, m: 12, d: 1, key: "")
        let b = dayEvent(losAngeles, y: 2026, m: 12, d: 1, key: "")
        #expect(a.periodStart != b.periodStart)
        #expect(TrackingEvent.dayDedupKey(dayStart: a.periodStart, calendar: newYork) == "day-2026-12-01")
        #expect(TrackingEvent.dayDedupKey(dayStart: b.periodStart, calendar: losAngeles) == "day-2026-12-01")
        var data = TrackingStoreData()
        data.upsert([dayEvent(newYork, y: 2026, m: 12, d: 1, key: "day-2026-12-01", value: 5000)], calendar: losAngeles)
        data.upsert([dayEvent(losAngeles, y: 2026, m: 12, d: 1, key: "day-2026-12-01", value: 9000)], calendar: losAngeles)
        #expect(data.events.count == 1 && data.events[0].measurement == 9000)
    }

    @Test("A new-style day absorbs the stored epoch-keyed event for that day and keeps its key and id")
    func legacyKeyIsAbsorbed() {
        var data = TrackingStoreData()
        var legacy = dayEvent(newYork, y: 2026, m: 12, d: 1, key: "")
        legacy = TrackingEvent(
            sourceID: .healthSteps, dedupKey: epochKey(legacy), measurement: 4000, unit: .steps, timestamp: legacy.timestamp,
            periodStart: legacy.periodStart, periodEnd: legacy.periodEnd, evidence: .deviceCorroborated
        )
        data.upsert([legacy], calendar: losAngeles)
        // After moving to Los Angeles the same day is read with that zone's boundaries.
        let reread = dayEvent(losAngeles, y: 2026, m: 12, d: 1, key: "day-2026-12-01", value: 9000)
        let changed = data.upsert([reread], calendar: losAngeles)
        #expect(data.events.count == 1, "one observation for the day, not two")
        #expect(data.events[0].id == legacy.id && data.events[0].dedupKey == legacy.dedupKey)
        #expect(data.events[0].measurement == 9000 && changed.count == 1)
        // Reading it again changes nothing.
        #expect(data.upsert([reread], calendar: losAngeles).isEmpty)
        #expect(data.events.count == 1)
    }

    @Test("Two epoch-keyed copies of one day, left by a time-zone change, collapse to one")
    func duplicatesCollapse() {
        var data = TrackingStoreData()
        for calendar in [newYork, losAngeles] {
            let base = dayEvent(calendar, y: 2026, m: 12, d: 1, key: "")
            data.upsert([TrackingEvent(
                sourceID: .healthSteps, dedupKey: epochKey(base), measurement: 6000, unit: .steps, timestamp: base.timestamp,
                periodStart: base.periodStart, periodEnd: base.periodEnd, evidence: .deviceCorroborated
            )], calendar: calendar)
        }
        #expect(data.events.count == 2)
        data.upsert([dayEvent(losAngeles, y: 2026, m: 12, d: 1, key: "day-2026-12-01", value: 7000)], calendar: losAngeles)
        #expect(data.events.count == 1 && data.events[0].measurement == 7000)
        // Another day and another source are untouched.
        data.upsert([dayEvent(losAngeles, y: 2026, m: 12, d: 2, key: "day-2026-12-02")], calendar: losAngeles)
        data.upsert([dayEvent(losAngeles, y: 2026, m: 12, d: 1, key: "day-2026-12-01", source: .healthDistance)], calendar: losAngeles)
        #expect(data.events.count == 3)
    }

    @Test("A source's sync is one write, and observations older than 400 days go while focus sessions stay")
    func syncIsOneWriteAndPrunes() async {
        let now = DevelopmentFixtures.referenceDate
        let old = TrackingEvent(
            sourceID: .healthSteps, dedupKey: "day-2025-01-01", measurement: 1, unit: .steps,
            timestamp: now.addingTimeInterval(-500 * 86_400),
            periodStart: now.addingTimeInterval(-500 * 86_400), periodEnd: now.addingTimeInterval(-499 * 86_400),
            evidence: .deviceCorroborated
        )
        let recent = TrackingEvent(
            sourceID: .healthSteps, dedupKey: "day-2026-11-30", measurement: 2, unit: .steps, timestamp: now.addingTimeInterval(-86_400),
            periodStart: now.addingTimeInterval(-86_400), periodEnd: now, evidence: .deviceCorroborated
        )
        let store = InMemoryTrackingStore()
        await store.upsert([old])
        let session = FocusSession(
            goalID: GoalID(), mode: .stopwatch, startedAt: now.addingTimeInterval(-700 * 86_400),
            endedAt: now.addingTimeInterval(-700 * 86_400 + 600), seconds: 600, outcome: .logged
        )
        await store.append(session)
        let anchorKey = TrackingSourceID("health-steps#me")
        let changed = await store.recordSync(
            events: [recent], anchor: TrackingAnchor(lastSync: now), anchorKey: anchorKey, at: now, for: .healthSteps
        )
        #expect(changed.count == 1)
        #expect(await store.events(source: .healthSteps).map(\.dedupKey) == ["day-2026-11-30"])
        #expect(await store.anchor(for: anchorKey)?.lastSync == now)
        #expect(await store.lastSuccessfulSync(for: .healthSteps) == now)
        #expect(await store.focusSessions(goalID: nil).count == 1)
    }
}

/// A provider that reports changes on demand and counts what it was asked for.
private final class ObservingProvider: TrackingProvider, TrackingChangeObserving, @unchecked Sendable {
    let sourceIDs: [TrackingSourceID]
    let isFixture = false
    private let lock = NSLock()
    private var reads = 0
    private var subscribed: [TrackingSourceID] = []
    private var continuations: [TrackingSourceID: [AsyncStream<Void>.Continuation]] = [:]
    private let burst: Int

    init(sources: [TrackingSourceID], burst: Int = 0) {
        sourceIDs = sources
        self.burst = burst
    }

    var readCount: Int {
        lock.withLock { reads }
    }

    var subscriptions: [TrackingSourceID] {
        lock.withLock { subscribed }
    }

    func availability(for _: TrackingSourceID) async -> TrackingAvailability {
        .available
    }

    func authorization(for _: TrackingSourceID) async -> TrackingAuthorization {
        .requested
    }

    func requestAuthorization(for _: TrackingSourceID) async -> TrackingAuthorization {
        .requested
    }

    func events(for _: TrackingSourceID, since _: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        lock.withLock { reads += 1 }
        return TrackingBatch(events: [], anchor: TrackingAnchor(lastSync: now))
    }

    func changes(for source: TrackingSourceID) -> AsyncStream<Void> {
        AsyncStream { continuation in
            lock.withLock {
                subscribed.append(source)
                continuations[source, default: []].append(continuation)
            }
            for _ in 0 ..< burst {
                continuation.yield()
            }
        }
    }

    func tick(_ source: TrackingSourceID) {
        let all = lock.withLock { continuations[source] ?? [] }
        all.forEach { $0.yield() }
    }
}

private actor Counter {
    private(set) var value = 0

    func bump() {
        value += 1
    }
}

@Suite("Review batch 1: tracking observers and recent-sync skipping")
@MainActor
struct ReviewBatchObserverTests {
    private let now = DevelopmentFixtures.referenceDate

    private func goal(_ deps: AppDependencies, source: TrackingSourceID, metric: GoalMetric, title: String) async throws -> Goal {
        let goal = Goal(
            ownerID: deps.currentUserID, title: title, category: .fitness,
            target: GoalTarget(metric: metric, value: source == .healthSteps ? 8000 : 1, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: source, createdAt: now.addingTimeInterval(-10 * 86_400)
        )
        try await deps.goals.save(goal)
        return goal
    }

    @Test("A burst of ticks from several sources reaches the caller once")
    func debounce() async throws {
        let provider = ObservingProvider(sources: [.healthSteps, .healthWorkouts], burst: 3)
        var deps = AppDependencies.preview
        deps.tracking.providers = [provider]
        _ = try await goal(deps, source: .healthSteps, metric: .count(unitLabel: "steps"), title: "Steps")
        _ = try await goal(deps, source: .healthWorkouts, metric: .completion, title: "Move")
        let yields = Counter()
        let stream = TrackingCoordinator(dependencies: deps).changes(debounce: .milliseconds(150), goalRefresh: .milliseconds(40))
        let consumer = Task { for await _ in stream {
            await yields.bump()
        } }
        try await Task.sleep(for: .milliseconds(700))
        consumer.cancel()
        #expect(await yields.value == 1)
        #expect(Set(provider.subscriptions) == [.healthSteps, .healthWorkouts])
    }

    @Test("Observers follow the goals: a source connected later is watched without restarting")
    func followsGoals() async throws {
        let provider = ObservingProvider(sources: [.healthSteps, .healthWorkouts])
        var deps = AppDependencies.preview
        deps.tracking.providers = [provider]
        _ = try await goal(deps, source: .healthSteps, metric: .count(unitLabel: "steps"), title: "Steps")
        let stream = TrackingCoordinator(dependencies: deps).changes(debounce: .milliseconds(20), goalRefresh: .milliseconds(40))
        let consumer = Task { for await _ in stream {} }
        try await Task.sleep(for: .milliseconds(200))
        #expect(Set(provider.subscriptions) == [.healthSteps])
        _ = try await goal(deps, source: .healthWorkouts, metric: .completion, title: "Move")
        try await Task.sleep(for: .milliseconds(300))
        consumer.cancel()
        #expect(Set(provider.subscriptions) == [.healthSteps, .healthWorkouts])
    }

    @Test("A source that read within two minutes is skipped unless an observer reported news; a plain sync always reads")
    func skipsRecentSync() async throws {
        let provider = ObservingProvider(sources: [.healthSteps])
        var deps = AppDependencies.preview
        deps.tracking.providers = [provider]
        _ = try await goal(deps, source: .healthSteps, metric: .count(unitLabel: "steps"), title: "Steps")
        let coordinator = TrackingCoordinator(dependencies: deps)
        await coordinator.sync(skipIfSyncedWithin: 120)
        #expect(provider.readCount == 1)
        await coordinator.sync(skipIfSyncedWithin: 120)
        #expect(provider.readCount == 1, "recent and nothing new: not read again")
        await coordinator.sync()
        #expect(provider.readCount == 2, "an explicit sync always reads")
        // An observer tick marks the source as having news.
        let stream = coordinator.changes(debounce: .milliseconds(10), goalRefresh: .milliseconds(30))
        let consumer = Task { for await _ in stream {} }
        try await Task.sleep(for: .milliseconds(150))
        provider.tick(.healthSteps)
        try await Task.sleep(for: .milliseconds(150))
        consumer.cancel()
        await coordinator.sync(skipIfSyncedWithin: 120)
        #expect(provider.readCount == 3)
    }
}
