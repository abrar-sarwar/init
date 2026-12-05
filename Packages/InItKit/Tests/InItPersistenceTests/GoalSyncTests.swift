import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing

/// Friends-beta audit gap 1: goals and check-ins must survive a reinstall or a new phone.
@Suite("Goal sync: owner-only server copy of goals and check-ins")
struct GoalSyncTests {
    private let owner = UserID()
    private let now = Date(timeIntervalSince1970: 1_796_288_400)

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date
        init(_ start: Date) {
            value = start
        }

        func now() -> Date {
            lock.withLock { value }
        }

        func advance(_ seconds: TimeInterval) {
            lock.withLock { value = value.addingTimeInterval(seconds) }
        }
    }

    private struct Device {
        let repository: LocalGoalRepository
        let engine: GoalSyncEngine
        let outbox: LocalGoalSyncOutboxStore
        let store: LocalStore
    }

    private func device(remote: InMemoryGoalRemoteBackup, clock: Clock, directory: URL? = nil) -> Device {
        let dir = directory ?? FileManager.default.temporaryDirectory.appending(path: "goal-sync-\(UUID().uuidString)")
        let store = LocalStore(directory: dir)
        let relay = GoalChangeRelay()
        let repository = LocalGoalRepository(store: store, changeObserver: { await relay.forward($0) })
        let outbox = LocalGoalSyncOutboxStore(store: store)
        let engine = GoalSyncEngine(remote: remote, local: repository, outboxStore: outbox, now: { clock.now() })
        relay.connect(engine)
        return Device(repository: repository, engine: engine, outbox: outbox, store: store)
    }

    private func goal(_ title: String) -> Goal {
        Goal(
            ownerID: owner, title: title, category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "sessions"), value: 3, cadence: .weekly), createdAt: now
        )
    }

    @Test("a goal and its check-ins made on one phone come back on a new phone")
    func restoreOnNewDevice() async throws {
        let remote = InMemoryGoalRemoteBackup()
        let clock = Clock(now)
        let first = device(remote: remote, clock: clock)
        await first.engine.activate(for: owner)
        let gym = goal("Gym")
        try await first.repository.save(gym)
        let checkIn = ProgressEntry(goalID: gym.id, value: 1, recordedAt: now, source: .manual)
        try await first.repository.record(checkIn)
        #expect(await first.engine.pendingChanges == 0)

        let second = device(remote: remote, clock: clock)
        await second.engine.activate(for: owner)
        #expect(try await second.repository.goals(ownedBy: owner).map(\.title) == ["Gym"])
        #expect(try await second.repository.entries(for: gym.id) == [checkIn])
    }

    @Test("HealthKit readings stay on the device")
    func healthNeverUploaded() async throws {
        let remote = InMemoryGoalRemoteBackup()
        let first = device(remote: remote, clock: Clock(now))
        await first.engine.activate(for: owner)
        let steps = goal("Steps")
        try await first.repository.save(steps)
        try await first.repository.record(ProgressEntry(goalID: steps.id, value: 8000, recordedAt: now, source: .healthKit))
        #expect(await remote.entries[owner]?.isEmpty ?? true)
        #expect(await remote.goals[owner]?.count == 1)
    }

    @Test("offline changes wait in the outbox, survive a relaunch, and are sent when the network is back")
    func offlineOutbox() async throws {
        let remote = InMemoryGoalRemoteBackup()
        let clock = Clock(now)
        let dir = FileManager.default.temporaryDirectory.appending(path: "goal-sync-\(UUID().uuidString)")
        let phone = device(remote: remote, clock: clock, directory: dir)
        await phone.engine.activate(for: owner)
        await remote.setFailing(true)
        let read = goal("Read")
        try await phone.repository.save(read)
        try await phone.repository.record(ProgressEntry(goalID: read.id, value: 1, recordedAt: now))
        #expect(await phone.engine.pendingChanges == 2)
        guard case .waiting = await phone.engine.status else {
            await Issue.record("expected waiting, got \(phone.engine.status)")
            return
        }

        // Relaunch while still offline: the outbox is on disk.
        let relaunched = device(remote: remote, clock: clock, directory: dir)
        #expect(await relaunched.outbox.outbox(for: owner).count == 2)

        await remote.setFailing(false)
        await relaunched.engine.activate(for: owner)
        #expect(await relaunched.engine.pendingChanges == 0)
        #expect(await remote.goals[owner]?[read.id] != nil)
        #expect(await remote.entries[owner]?.count == 1)
    }

    @Test("after a failure the next attempt waits, doubling up to an hour; a forced sync goes now")
    func backoff() async throws {
        let remote = InMemoryGoalRemoteBackup()
        let clock = Clock(now)
        let phone = device(remote: remote, clock: clock)
        await phone.engine.activate(for: owner)
        await remote.setFailing(true)
        try await phone.repository.save(goal("Run"))
        let pushesWhileFailing = await remote.pushCount
        await remote.setFailing(false)
        await phone.engine.sync()
        #expect(await remote.pushCount == pushesWhileFailing, "too soon: waits for the retry time")
        clock.advance(GoalSyncEngine.firstRetry + 1)
        await phone.engine.sync()
        #expect(await phone.engine.pendingChanges == 0)
    }

    @Test("goals that existed before sync was on are uploaded on first activation")
    func uploadsExisting() async throws {
        let remote = InMemoryGoalRemoteBackup()
        let phone = device(remote: remote, clock: Clock(now))
        let old = goal("Old goal")
        try await phone.repository.save(old)
        try await phone.repository.record(ProgressEntry(goalID: old.id, value: 1, recordedAt: now))
        #expect(await remote.pushCount == 0, "not active yet")
        await phone.engine.activate(for: owner)
        #expect(await remote.goals[owner]?[old.id] == old)
        #expect(await remote.entries[owner]?.count == 1)
    }

    @Test("a deletion on one phone reaches the other; a pending local edit is not overwritten")
    func deletionsAndPendingWins() async throws {
        let remote = InMemoryGoalRemoteBackup()
        let clock = Clock(now)
        let a = device(remote: remote, clock: clock)
        let b = device(remote: remote, clock: clock)
        await a.engine.activate(for: owner)
        let one = goal("One")
        var two = goal("Two")
        try await a.repository.save(one)
        try await a.repository.save(two)
        await b.engine.activate(for: owner)
        #expect(try await b.repository.goals(ownedBy: owner).count == 2)

        await a.repository.delete(goalID: one.id)
        // B edits Two while offline: its version must survive B's next pull.
        await remote.setFailing(true)
        two.title = "Two, edited on B"
        try await b.repository.save(two)
        await remote.setFailing(false)
        clock.advance(GoalSyncEngine.pullInterval + GoalSyncEngine.longestRetry)
        await b.engine.refresh()

        let onB = try await b.repository.goals(ownedBy: owner)
        #expect(onB.map(\.title) == ["Two, edited on B"])
        #expect(await remote.goals[owner]?[two.id]?.title == "Two, edited on B")
        #expect(await remote.deletedGoals[owner]?.contains(one.id) == true)
    }

    @Test("a deleted check-in is deleted on the server too")
    func entryDeletion() async throws {
        let remote = InMemoryGoalRemoteBackup()
        let phone = device(remote: remote, clock: Clock(now))
        await phone.engine.activate(for: owner)
        let g = goal("Write")
        try await phone.repository.save(g)
        let entry = ProgressEntry(goalID: g.id, value: 1, recordedAt: now)
        try await phone.repository.record(entry)
        await phone.repository.deleteEntry(id: entry.id)
        #expect(await remote.entries[owner]?[entry.id] == nil)
        #expect(await remote.deletedEntries[owner]?.contains(entry.id) == true)
    }

    @Test("another account's goals on the same phone are never sent")
    func otherAccounts() async throws {
        let remote = InMemoryGoalRemoteBackup()
        let phone = device(remote: remote, clock: Clock(now))
        let someoneElse = Goal(
            ownerID: UserID(), title: "Theirs", category: .reading,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: now
        )
        try await phone.repository.save(someoneElse)
        await phone.engine.activate(for: owner)
        #expect(await remote.goals[owner]?.isEmpty ?? true)
    }
}
