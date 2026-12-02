import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

/// A clock the test moves by hand. Wall and steady readings advance together unless told otherwise.
final class FakeTime: FocusTimeSource, @unchecked Sendable {
    private let lock = NSLock()
    private var wall = Date(timeIntervalSince1970: 1_800_000_000)
    private var mono: TimeInterval = 10_000

    func sample() -> ClockAnchor {
        lock.withLock { ClockAnchor(wall: wall, mono: mono) }
    }

    func advance(_ seconds: TimeInterval) {
        lock.withLock {
            wall = wall.addingTimeInterval(seconds)
            mono += seconds
        }
    }

    func setWallOnly(_ shift: TimeInterval) {
        lock.withLock { wall = wall.addingTimeInterval(shift) }
    }
}

@MainActor
@Suite("Focus session controller")
struct FocusSessionControllerTests {
    private func world(
        me: UserID = UserID(), time: FakeTime = FakeTime(), ledger: FocusLedger? = nil, goal: Goal? = nil,
        history: (any FocusHistoryStoring)? = nil, store: (any ActiveFocusSessionStoring)? = nil
    ) -> (deps: AppDependencies, goal: Goal, time: FakeTime) {
        var deps = AppDependencies.preview
        deps.currentUserID = me
        let g = goal ?? Goal(
            ownerID: me,
            title: "Study",
            category: .education,
            target: GoalTarget(metric: .duration, value: 7200, cadence: .daily)
        )
        deps.goals = InMemoryGoalRepository(goals: [g])
        deps.focusTime = time
        deps.focusRooms = ledger ?? FocusLedger { _, _ in FocusLedger.Access(isFriend: true, isCircleMember: false, isBlocked: false) }
        deps.focusHistory = history ?? InMemoryFocusHistory()
        deps.focusSessionStore = store ?? InMemoryActiveFocusSessionStore()
        deps.friends = nil
        return (deps, g, time)
    }

    @Test("a session counts down from timestamps, pauses, and logs once with a stable entry")
    func soloSession() async throws {
        let w = world()
        let c = FocusSessionController(dependencies: w.deps)
        await c.load()
        c.plan = .quick(minutes: 25)
        c.selectedGoalID = w.goal.id
        await c.start()
        #expect(c.active != nil && c.isRunning)
        w.time.advance(600)
        await c.refresh()
        #expect(c.snapshot?.focusedSeconds == 600)
        await c.pause()
        w.time.advance(3600)
        await c.refresh()
        #expect(c.snapshot?.focusedSeconds == 600, "paused time is not counted")
        await c.resume()
        w.time.advance(1200)
        await c.refresh()
        #expect(c.completion?.record.focusedSeconds == 1500, "the plan ended: credit stops at 25 minutes")
        #expect(c.completion?.record.completedPlan == true)
        let entries = try await w.deps.goals.entries(for: w.goal.id)
        #expect(entries.count == 1 && entries.first?.value == 1500 && entries.first?.source == .timer)
        #expect(c.active == nil)
    }

    @Test("ending twice, or finishing again after a retry, does not log the session twice")
    func idempotent() async throws {
        let w = world()
        let c = FocusSessionController(dependencies: w.deps)
        await c.load()
        c.plan = .stopwatch
        c.selectedGoalID = w.goal.id
        await c.start()
        w.time.advance(1800)
        await c.end()
        await c.end()
        #expect(try await w.deps.goals.entries(for: w.goal.id).count == 1)
        #expect(await w.deps.focusHistory.records(for: w.deps.currentUserID).count == 1)
        #expect(c.completion?.endedEarly == false, "an open-ended stopwatch has no plan to end early")
    }

    @Test("a force quit mid-session: the next launch resumes, and finishes if the plan ran out meanwhile")
    func relaunch() async {
        let me = UserID()
        let time = FakeTime()
        let store = InMemoryActiveFocusSessionStore()
        let history = InMemoryFocusHistory()
        let a = world(me: me, time: time, history: history, store: store)
        let first = FocusSessionController(dependencies: a.deps)
        await first.load()
        first.plan = .quick(minutes: 25)
        first.selectedGoalID = a.goal.id
        await first.start()
        time.advance(300)
        // The app is killed here. A new controller reads what was saved.
        let second = FocusSessionController(dependencies: a.deps)
        await second.load()
        #expect(second.active != nil)
        #expect(second.snapshot?.focusedSeconds == 300)
        // The plan runs out while the app is closed.
        time.advance(3 * 3600)
        let third = FocusSessionController(dependencies: a.deps)
        await third.load()
        #expect(third.completion?.record.focusedSeconds == 1500)
        #expect(third.active == nil && store.load(for: me) == nil)
        #expect(await history.records(for: me).count == 1)
    }

    @Test("changing the device clock mid-session changes nothing")
    func clockChange() async {
        let w = world()
        let c = FocusSessionController(dependencies: w.deps)
        await c.load()
        c.plan = .quick(minutes: 25)
        await c.start()
        w.time.advance(300)
        w.time.setWallOnly(5 * 3600)
        await c.refresh()
        #expect(c.snapshot?.focusedSeconds == 300)
        #expect(c.clockWasAdjusted)
    }

    @Test("a session under a minute is not kept")
    func tooShort() async {
        let w = world()
        let c = FocusSessionController(dependencies: w.deps)
        await c.load()
        c.plan = .stopwatch
        await c.start()
        w.time.advance(20)
        await c.end()
        #expect(c.completion?.wasTooShort == true)
        #expect(await w.deps.focusHistory.records(for: w.deps.currentUserID).isEmpty)
    }

    @Test("an account's saved session is never read by another account")
    func accountsAreSeparate() async {
        let store = InMemoryActiveFocusSessionStore()
        let time = FakeTime()
        let a = world(time: time, store: store)
        let ca = FocusSessionController(dependencies: a.deps)
        await ca.load()
        ca.plan = .stopwatch
        await ca.start()
        let b = world(time: time, store: store)
        let cb = FocusSessionController(dependencies: b.deps)
        await cb.load()
        #expect(cb.active == nil)
    }

    @Test("a 90-minute session unlocks Deep Work once, and the night scene with it; finishing again unlocks nothing new")
    func deepWork() async {
        let w = world()
        let c = FocusSessionController(dependencies: w.deps)
        await c.load()
        #expect(!c.unlockedEnvironments.contains(.nightStudy))
        c.plan = .deep(minutes: 90)
        c.selectedGoalID = w.goal.id
        await c.start()
        w.time.advance(90 * 60)
        await c.refresh()
        #expect(c.completion?.unlocked.map(\.achievementID).contains(.deepWork) == true)
        c.dismissCompletion()
        await c.load()
        #expect(c.unlockedEnvironments.contains(.nightStudy))
        // A second 90-minute session does not unlock it again.
        c.plan = .deep(minutes: 90)
        await c.start()
        w.time.advance(90 * 60 + 5)
        await c.refresh()
        #expect(c.completion?.unlocked.isEmpty == true)
        let ledger = await w.deps.achievementLedger.ledger(for: w.deps.currentUserID)
        let focusKeys = ledger.events.filter { $0.idempotencyKey.hasPrefix("focus:") }
        #expect(focusKeys.count == 2, "each session is one focus event, however many paths report it")
    }

    @Test("a shared session unlocks Focus Together; a solo one never does")
    func focusTogether() async throws {
        var t = twoAccounts()
        t.host.deps.friends = EmptyFriendsForTests()
        let host = FocusSessionController(dependencies: t.host.deps)
        await host.load()
        host.plan = .shared(minutes: 10)
        host.audience = .friends
        await host.start()
        let guest = FocusSessionController(dependencies: t.guest.deps)
        await guest.load()
        try await guest.join(#require(guest.joinable.first))
        t.time.advance(10 * 60)
        await guest.refresh()
        await host.refresh()
        #expect(guest.completion?.unlocked.map(\.achievementID).contains(.focusTogether) == true)
        let solo = world()
        let c = FocusSessionController(dependencies: solo.deps)
        await c.load()
        c.plan = .quick(minutes: 10)
        await c.start()
        solo.time.advance(10 * 60)
        await c.refresh()
        #expect(c.completion?.unlocked.map(\.achievementID).contains(.focusTogether) != true)
    }

    // MARK: Rooms

    private func twoAccounts() -> (host: (deps: AppDependencies, goal: Goal, time: FakeTime), guest: (
        deps: AppDependencies,
        goal: Goal,
        time: FakeTime
    ), time: FakeTime) {
        let time = FakeTime()
        let ledger = FocusLedger { _, _ in FocusLedger.Access(isFriend: true, isCircleMember: false, isBlocked: false) }
        var host = world(me: UserID(), time: time, ledger: ledger)
        var guest = world(me: UserID(), time: time, ledger: ledger)
        let profiles = InMemoryProfileRepository(profiles: [
            UserProfile(id: host.deps.currentUserID, handle: "host", displayName: "Host", onboardingCompletedAt: Date()),
            UserProfile(id: guest.deps.currentUserID, handle: "guest", displayName: "Guest", onboardingCompletedAt: Date()),
        ])
        host.deps.profiles = profiles
        guest.deps.profiles = profiles
        return (host, guest, time)
    }

    @Test("two accounts focus together: the guest follows the room and both finish with shared time")
    func sharedRoom() async throws {
        var t = twoAccounts()
        t.host.deps.friends = EmptyFriendsForTests()
        let host = FocusSessionController(dependencies: t.host.deps)
        await host.load()
        host.plan = .shared(minutes: 50)
        host.audience = .friends
        host.selectedGoalID = t.host.goal.id
        await host.start()
        #expect(host.active?.roomID != nil, "the room was opened")
        t.time.advance(600)
        let guest = FocusSessionController(dependencies: t.guest.deps)
        await guest.load()
        #expect(guest.joinable.count == 1, "the guest sees the open room")
        try await guest.join(#require(guest.joinable.first))
        #expect(guest.active != nil)
        #expect(guest.snapshot?.focusedSeconds == 0, "nothing is credited from before they arrived")
        t.time.advance(1200)
        await guest.refresh()
        await host.refresh()
        await host.refreshRoom()
        await guest.refreshRoom()
        #expect(host.roomPeople.count == 2)
        #expect(guest.snapshot?.focusedSeconds == 1200)
        await guest.end()
        await host.end()
        let g = try #require(guest.completion?.record)
        #expect(g.companions == [t.host.deps.currentUserID])
        #expect(g.togetherSeconds > 0)
        let h = try #require(host.completion?.record)
        #expect(h.companions == [t.guest.deps.currentUserID])
        #expect(host.completion?.participantCount == 2)
    }

    @Test("if the room cannot be opened the session carries on alone and remembers to retry")
    func offlineRoom() async {
        struct Down: FocusRoomRepository {
            func rooms(visibleTo _: UserID, now _: Date) async throws -> [FocusRoomSummary] {
                throw URLError(.notConnectedToInternet)
            }

            func room(
                _: FocusRoomID,
                viewer _: UserID,
                now _: Date
            ) async throws -> FocusRoomSummary {
                throw URLError(.notConnectedToInternet)
            }

            func open(
                _: FocusRoom,
                intent _: FocusIntent,
                viewer _: UserID,
                now _: Date
            ) async throws -> FocusRoomSummary {
                throw URLError(.notConnectedToInternet)
            }

            func join(
                _: FocusRoomID,
                intent _: FocusIntent,
                viewer _: UserID,
                eventID _: UUID,
                now _: Date
            ) async throws -> FocusRoomSummary {
                throw URLError(.notConnectedToInternet)
            }

            func record(
                _: FocusRoomEvent.Kind,
                in _: FocusRoomID,
                viewer _: UserID,
                eventID _: UUID,
                now _: Date
            ) async throws -> FocusRoomSummary {
                throw URLError(.notConnectedToInternet)
            }

            func intents(in _: FocusRoomID, viewer _: UserID) async throws -> [UserID: FocusIntent] {
                [:]
            }
        }
        var w = world()
        w.deps.focusRooms = Down()
        w.deps.friends = EmptyFriendsForTests()
        let c = FocusSessionController(dependencies: w.deps)
        await c.load()
        c.plan = .quick(minutes: 25)
        c.audience = .friends
        await c.start()
        #expect(c.active?.needsRoom == true && c.isRunning)
        w.time.advance(1500)
        await c.refresh()
        #expect(c.completion?.record.focusedSeconds == 1500, "offline focus still counts")
    }
}

struct EmptyFriendsForTests: FriendRepository {
    func search(handle _: String, viewer _: UserID) async throws -> [FriendProfile] {
        []
    }

    func connections(viewer _: UserID) async throws -> [FriendConnection] {
        []
    }

    func apply(_: FriendshipAction, to _: UserID, viewer _: UserID) async throws {}
}
