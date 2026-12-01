import Foundation
import InItCore
import Testing

@Suite("Shared focus")
struct SharedFocusTests {
    private let host = UserID()
    private let friend = UserID()
    private let stranger = UserID()
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    private func at(_ minutes: Double) -> Date {
        start.addingTimeInterval(minutes * 60)
    }

    private func room(_ access: FocusRoomAccess = .friends, minutes: Double? = 60) -> FocusRoom {
        FocusRoom(
            hostID: host,
            title: "Lock in",
            access: access,
            startsAt: start,
            plannedSeconds: minutes.map { $0 * 60 },
            createdAt: start
        )
    }

    private func event(
        _ room: FocusRoom,
        _ user: UserID,
        _ kind: FocusRoomEvent.Kind,
        _ minutes: Double,
        id: UUID = UUID()
    ) -> FocusRoomEvent {
        FocusRoomEvent(id: id, roomID: room.id, userID: user, kind: kind, at: at(minutes))
    }

    @Test("Who may join: the host always, friends of the host, circle members, the invited; never across a block")
    func joining() {
        let circle = CircleID()
        #expect(FocusRoomRules.canJoin(room(.solo), user: host, isFriendOfHost: false, isCircleMember: false, isBlockedWithHost: false))
        #expect(!FocusRoomRules.canJoin(room(.solo), user: friend, isFriendOfHost: true, isCircleMember: true, isBlockedWithHost: false))
        #expect(FocusRoomRules.canJoin(room(.friends), user: friend, isFriendOfHost: true, isCircleMember: false, isBlockedWithHost: false))
        #expect(!FocusRoomRules.canJoin(
            room(.friends),
            user: stranger,
            isFriendOfHost: false,
            isCircleMember: true,
            isBlockedWithHost: false
        ))
        #expect(FocusRoomRules.canJoin(
            room(.circle(circle)),
            user: stranger,
            isFriendOfHost: false,
            isCircleMember: true,
            isBlockedWithHost: false
        ))
        #expect(FocusRoomRules.canJoin(
            room(.invited([friend])),
            user: friend,
            isFriendOfHost: false,
            isCircleMember: false,
            isBlockedWithHost: false
        ))
        #expect(!FocusRoomRules.canJoin(
            room(.invited([friend])),
            user: stranger,
            isFriendOfHost: true,
            isCircleMember: true,
            isBlockedWithHost: false
        ))
        #expect(!FocusRoomRules.canJoin(room(.friends), user: friend, isFriendOfHost: true, isCircleMember: true, isBlockedWithHost: true))
    }

    @Test("Each person earns their own time: a late joiner only from joining, a pause only for the one who paused")
    func ownCredit() throws {
        let lockIn = room()
        let events = [
            event(lockIn, host, .join, 0),
            event(lockIn, friend, .join, 20), // joins twenty minutes in
            event(lockIn, host, .pause, 30), event(lockIn, host, .resume, 40), // the host takes ten minutes off
        ]
        let summary = FocusRoomRules.summary(of: lockIn, events: events, now: at(50))
        let hostTime = try #require(summary.participation(of: host))
        let friendTime = try #require(summary.participation(of: friend))
        #expect(hostTime.focusedSeconds == TimeInterval(40 * 60), "fifty minutes less a ten-minute pause")
        #expect(friendTime.focusedSeconds == TimeInterval(30 * 60), "from minute twenty, and the host's pause didn't stop them")
        #expect(hostTime.state == .focusing && friendTime.state == .focusing)
        #expect(summary.combinedSeconds == TimeInterval(70 * 60) && summary.presentCount == 2)
        #expect(summary.remainingSeconds(now: at(50)) == TimeInterval(10 * 60))
        #expect(summary.isOpen)
    }

    @Test("The host leaving doesn't end the room; it ends at its planned time or when the last person leaves")
    func endings() {
        let lockIn = room()
        var events = [event(lockIn, host, .join, 0), event(lockIn, friend, .join, 5), event(lockIn, host, .leave, 15)]
        var summary = FocusRoomRules.summary(of: lockIn, events: events, now: at(30))
        #expect(summary.isOpen, "the friend is still focusing")
        #expect(summary.participation(of: host)?.focusedSeconds == TimeInterval(15 * 60))
        #expect(summary.participation(of: host)?.state == .left)
        // Nobody leaves: the room closes at its planned hour, and time stops counting there.
        summary = FocusRoomRules.summary(of: lockIn, events: events, now: at(200))
        #expect(summary.endedAt == at(60) && summary.participation(of: friend)?.focusedSeconds == TimeInterval(55 * 60))
        // In an open-ended room, the last person leaving ends it.
        let open = room(minutes: nil)
        events = [event(open, host, .join, 0), event(open, host, .leave, 25)]
        summary = FocusRoomRules.summary(of: open, events: events, now: at(90))
        #expect(summary.endedAt == at(25) && summary.combinedSeconds == TimeInterval(25 * 60))
    }

    @Test("Replayed and out-of-order events count once, and the device's clock is never used")
    func duplicatesAndOrder() {
        let lockIn = room()
        let join = event(lockIn, friend, .join, 10)
        let pause = event(lockIn, friend, .pause, 20)
        let resume = event(lockIn, friend, .resume, 25)
        let once = FocusRoomRules.summary(of: lockIn, events: [event(lockIn, host, .join, 0), join, pause, resume], now: at(40))
        let replayed = FocusRoomRules.summary(
            of: lockIn,
            events: [resume, join, pause, join, resume, pause, event(lockIn, host, .join, 0)],
            now: at(40)
        )
        #expect(replayed.participation(of: friend)?.focusedSeconds == once.participation(of: friend)?.focusedSeconds)
        #expect(once.participation(of: friend)?.focusedSeconds == TimeInterval(25 * 60))
        // A second join while still in the room, or a pause while paused, changes nothing.
        let noisy = FocusRoomRules.summary(
            of: lockIn,
            events: [
                event(lockIn, friend, .join, 10),
                event(lockIn, friend, .join, 12),
                event(lockIn, friend, .pause, 20),
                event(lockIn, friend, .pause, 22),
                event(lockIn, friend, .resume, 25)
            ],
            now: at(40)
        )
        #expect(noisy.participation(of: friend)?.focusedSeconds == TimeInterval(25 * 60))
        // Events before the room opened don't count.
        let early = FocusRoomRules.summary(of: lockIn, events: [event(lockIn, friend, .join, -30)], now: at(10))
        #expect(early.participation(of: friend)?.focusedSeconds == TimeInterval(10 * 60))
    }

    @Test("Reconnecting after a dropped connection: leaving and rejoining counts only the time inside the room")
    func rejoin() {
        let lockIn = room()
        let events = [event(lockIn, friend, .join, 0), event(lockIn, friend, .leave, 10), event(lockIn, friend, .join, 25)]
        let summary = FocusRoomRules.summary(of: lockIn, events: events, now: at(35))
        #expect(summary.participation(of: friend)?.focusedSeconds == TimeInterval(20 * 60))
        #expect(summary.participation(of: friend)?.state == .focusing)
        #expect(summary.participation(of: friend)?.joinedAt == at(0))
    }

    @Test("Logging to a goal: once per person and room, only after a minute, never someone else's goal name")
    func logging() throws {
        let lockIn = room()
        let goal = GoalID()
        let summary = FocusRoomRules.summary(
            of: lockIn,
            events: [event(lockIn, friend, .join, 0), event(lockIn, friend, .leave, 30)],
            now: at(60)
        )
        let part = try #require(summary.participation(of: friend))
        let first = try #require(FocusRoomRules.entry(for: part, in: lockIn, goal: goal, endedAt: at(60)))
        let again = try #require(FocusRoomRules.entry(for: part, in: lockIn, goal: goal, endedAt: at(60)))
        #expect(first.id == again.id && first.value == TimeInterval(30 * 60) && first.source == .timer && first.recordedAt == at(30))
        let short = FocusRoomRules.summary(
            of: lockIn,
            events: [event(lockIn, friend, .join, 0), event(lockIn, friend, .leave, 0.5)],
            now: at(1)
        )
        #expect(try FocusRoomRules.entry(for: #require(short.participation(of: friend)), in: lockIn, goal: goal, endedAt: at(1)) == nil)
        #expect(FocusIntent(sharedNote: "   ").sharedNote == nil)
        #expect(FocusIntent(sharedNote: String(repeating: "a", count: 200)).sharedNote?.count == FocusRoomRules.maximumNoteLength)
        #expect(PomodoroRhythm(focusMinutes: 25, breakMinutes: 5).isBreak(atElapsed: 26 * 60))
        #expect(!PomodoroRhythm(focusMinutes: 25, breakMinutes: 5).isBreak(atElapsed: 31 * 60))
    }

    @Test("The ledger: authorization, idempotent events, private goal links, and solo rooms nobody else sees")
    func ledger() async throws {
        let friendID = friend
        let ledger = FocusLedger { viewer, _ in
            FocusLedger.Access(isFriend: viewer == friendID, isCircleMember: false, isBlocked: false)
        }
        let myGoal = GoalID()
        let lockIn = room()
        _ = try await ledger.open(lockIn, intent: FocusIntent(sharedNote: "Finance reading", goalID: myGoal), viewer: host, now: at(0))
        // A friend sees it and joins late with their own goal; a stranger sees nothing and can't join.
        #expect(try await ledger.rooms(visibleTo: friend, now: at(5)).map(\.room.id) == [lockIn.id])
        #expect(try await ledger.rooms(visibleTo: stranger, now: at(5)).isEmpty)
        await #expect(throws: FocusRoomError.notAllowed) {
            _ = try await ledger.join(lockIn.id, intent: FocusIntent(), viewer: self.stranger, eventID: UUID(), now: at(6))
        }
        let theirGoal = GoalID()
        let joinID = UUID()
        _ = try await ledger.join(
            lockIn.id,
            intent: FocusIntent(sharedNote: "Swift", goalID: theirGoal),
            viewer: friend,
            eventID: joinID,
            now: at(10)
        )
        _ = try await ledger.join(lockIn.id, intent: FocusIntent(), viewer: friend, eventID: joinID, now: at(11))
        let pauseID = UUID()
        _ = try await ledger.record(.pause, in: lockIn.id, viewer: friend, eventID: pauseID, now: at(20))
        _ = try await ledger.record(.pause, in: lockIn.id, viewer: friend, eventID: pauseID, now: at(21))
        _ = try await ledger.record(.resume, in: lockIn.id, viewer: friend, eventID: UUID(), now: at(25))
        let summary = try await ledger.room(lockIn.id, viewer: host, now: at(30))
        #expect(summary.participation(of: friend)?.focusedSeconds == TimeInterval(15 * 60))
        #expect(summary.participation(of: host)?.focusedSeconds == TimeInterval(30 * 60))
        // Notes are shared; goal links stay with their owner.
        let seenByHost = try await ledger.intents(in: lockIn.id, viewer: host)
        #expect(seenByHost[friend]?.sharedNote == "Swift" && seenByHost[friend]?.goalID == nil)
        #expect(seenByHost[host]?.goalID == myGoal)
        // Someone not in the room can't pause it.
        await #expect(throws: (any Error).self) {
            _ = try await ledger.record(.pause, in: lockIn.id, viewer: self.stranger, eventID: UUID(), now: at(31))
        }
        // A solo room isn't listed for friends.
        let alone = FocusRoom(hostID: host, title: "Quiet", access: .solo, startsAt: at(0), plannedSeconds: 1800, createdAt: at(0))
        _ = try await ledger.open(alone, intent: FocusIntent(), viewer: host, now: at(0))
        #expect(try await ledger.rooms(visibleTo: friend, now: at(5)).map(\.room.id) == [lockIn.id])
        // After it ends, nobody can join.
        await #expect(throws: FocusRoomError.ended) {
            _ = try await ledger.join(lockIn.id, intent: FocusIntent(), viewer: self.friend, eventID: UUID(), now: at(90))
        }
    }
}
