import Foundation

// Shared focus ("Lock In"): one room with a shared clock, and everyone in it on their own terms.
//
// - The room's clock is the server's. A client's own countdown is only for display; credit is
//   always computed from the times recorded in the room (`FocusRoomEvent.at`), never from a timer
//   that kept running on a phone.
// - Each person's credit is their own: from when they joined to when they left or the room ended,
//   minus their own pauses. Joining late earns only the time after joining. One person pausing
//   doesn't pause anyone else, and the host leaving doesn't end the room.
// - Every change is an event with its own identifier. A replayed event (a retry, a reconnect, a
//   duplicate delivery) changes nothing, so the same room always adds up the same way.
// - What someone is working on is theirs. A room shows a participant's shared note only if they
//   wrote one, and never the name of a goal they linked.

public typealias FocusRoomID = Identifier<FocusRoom>

/// Who may find and join a room.
public enum FocusRoomAccess: Sendable, Codable, Hashable {
    /// Just the host. Nobody can join.
    case solo
    /// The host's accepted friends.
    case friends
    /// Members of one circle.
    case circle(CircleID)
    /// Only the people the host invited.
    case invited([UserID])

    public var title: String {
        switch self {
        case .solo: "Just me"
        case .friends: "Friends can join"
        case .circle: "Circle can join"
        case .invited: "Invite only"
        }
    }
}

/// Optional work and break rhythm. Breaks are shown, not enforced: a person keeps credit for any
/// time they stay focused through a break, and pausing is always their own choice.
public struct PomodoroRhythm: Sendable, Codable, Hashable {
    public var focusMinutes: Int
    public var breakMinutes: Int

    public init(focusMinutes: Int = 25, breakMinutes: Int = 5) {
        self.focusMinutes = min(120, max(5, focusMinutes))
        self.breakMinutes = min(30, max(1, breakMinutes))
    }

    /// Whether `elapsed` seconds into the room falls in a break.
    public func isBreak(atElapsed elapsed: TimeInterval) -> Bool {
        let cycle = TimeInterval((focusMinutes + breakMinutes) * 60)
        guard cycle > 0 else { return false }
        return elapsed.truncatingRemainder(dividingBy: cycle) >= TimeInterval(focusMinutes * 60)
    }
}

/// When a room repeats. A repeat is a new room on its own day, opened by its host.
public enum FocusRecurrence: String, Sendable, Codable, Hashable, CaseIterable {
    case none
    case daily
    case weekdays
    case weekly
}

public struct FocusRoom: Identifiable, Sendable, Codable, Hashable {
    public let id: FocusRoomID
    public let hostID: UserID
    public var title: String
    public var access: FocusRoomAccess
    /// When the room opens. For a scheduled room this is in the future until it starts.
    public let startsAt: Date
    /// How long the room runs. `nil` runs until everyone has left.
    public var plannedSeconds: TimeInterval?
    public var pomodoro: PomodoroRhythm?
    public var recurrence: FocusRecurrence
    public let createdAt: Date

    public init(
        id: FocusRoomID = FocusRoomID(),
        hostID: UserID,
        title: String,
        access: FocusRoomAccess = .solo,
        startsAt: Date,
        plannedSeconds: TimeInterval? = nil,
        pomodoro: PomodoroRhythm? = nil,
        recurrence: FocusRecurrence = .none,
        createdAt: Date
    ) {
        self.id = id
        self.hostID = hostID
        self.title = title
        self.access = access
        self.startsAt = startsAt
        self.plannedSeconds = plannedSeconds.map { min(FocusRoomRules.maximumSeconds, max(60, $0)) }
        self.pomodoro = pomodoro
        self.recurrence = recurrence
        self.createdAt = createdAt
    }

    /// When the room closes by its plan. `nil` for an open-ended room.
    public var plannedEnd: Date? {
        plannedSeconds.map { startsAt.addingTimeInterval($0) }
    }
}

/// Something that happened in a room, stamped by the server.
public struct FocusRoomEvent: Identifiable, Sendable, Codable, Hashable {
    public enum Kind: String, Sendable, Codable, Hashable {
        case join
        case pause
        case resume
        case leave
    }

    /// Chosen by the device that sent it. The same event sent twice has the same id.
    public let id: UUID
    public let roomID: FocusRoomID
    public let userID: UserID
    public let kind: Kind
    /// The server's time. A device's own clock is never used for credit.
    public let at: Date

    public init(id: UUID = UUID(), roomID: FocusRoomID, userID: UserID, kind: Kind, at: Date) {
        self.id = id
        self.roomID = roomID
        self.userID = userID
        self.kind = kind
        self.at = at
    }
}

/// What a participant chose to say about what they're doing, and which goal it counts toward.
public struct FocusIntent: Sendable, Codable, Hashable {
    /// Shown to the room. Empty or `nil` shows nothing.
    public var sharedNote: String?
    /// The participant's own goal. Never shown to anyone else.
    public var goalID: GoalID?

    public init(sharedNote: String? = nil, goalID: GoalID? = nil) {
        let note = sharedNote?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sharedNote = note.flatMap { $0.isEmpty ? nil : String($0.prefix(FocusRoomRules.maximumNoteLength)) }
        self.goalID = goalID
    }
}

/// One person's time in a room, worked out from the room's events.
public struct FocusParticipation: Identifiable, Sendable, Hashable {
    public enum State: String, Sendable {
        case focusing
        case paused
        case left
    }

    public let userID: UserID
    public let joinedAt: Date
    public let leftAt: Date?
    public let state: State
    /// Seconds focused: inside the room's open time, after joining, before leaving, outside pauses.
    public let focusedSeconds: TimeInterval

    public var id: UserID {
        userID
    }
}

public struct FocusRoomSummary: Sendable, Hashable {
    public let room: FocusRoom
    public let participants: [FocusParticipation]
    /// When the room ended: its planned end, or when the last person left. `nil` while it runs.
    public let endedAt: Date?

    public var isOpen: Bool {
        endedAt == nil
    }

    /// Everyone's focused time added together. Each person's own time is still their own.
    public var combinedSeconds: TimeInterval {
        participants.reduce(0) { $0 + $1.focusedSeconds }
    }

    /// People in the room right now.
    public var presentCount: Int {
        participants.count { $0.state != .left }
    }

    public func participation(of user: UserID) -> FocusParticipation? {
        participants.first { $0.userID == user }
    }

    /// Seconds left by the room's plan, from the server's `now`. `nil` for an open-ended room.
    public func remainingSeconds(now: Date) -> TimeInterval? {
        room.plannedEnd.map { max(0, $0.timeIntervalSince(now)) }
    }
}

public enum FocusRoomError: Error, Sendable, Hashable, LocalizedError {
    case notAllowed
    case notStarted
    case ended
    case notInRoom
    case full

    public var errorDescription: String? {
        switch self {
        case .notAllowed: "This session isn't open to you."
        case .notStarted: "This session hasn't started yet."
        case .ended: "This session has ended."
        case .notInRoom: "You're not in this session."
        case .full: "This session is full."
        }
    }
}

/// The rules for rooms. Pure: the server applies the same ones, and every rule has a test.
public enum FocusRoomRules {
    /// A room runs at most this long.
    public static let maximumSeconds: TimeInterval = 4 * 3600
    /// A session shorter than this isn't logged to a goal.
    public static let minimumLoggedSeconds: TimeInterval = 60
    public static let maximumParticipants = 24
    public static let maximumNoteLength = 80

    /// Whether `user` may join `room`.
    /// - Parameters:
    ///   - isFriendOfHost: an accepted friendship with the host, in either direction.
    ///   - isCircleMember: membership of the room's circle, when it has one.
    ///   - isBlockedWithHost: a block between the user and the host, in either direction.
    public static func canJoin(
        _ room: FocusRoom,
        user: UserID,
        isFriendOfHost: Bool,
        isCircleMember: Bool,
        isBlockedWithHost: Bool
    ) -> Bool {
        if user == room.hostID {
            return true
        }
        guard !isBlockedWithHost else { return false }
        switch room.access {
        case .solo: return false
        case .friends: return isFriendOfHost
        case .circle: return isCircleMember
        case let .invited(people): return people.contains(user)
        }
    }

    /// Works out the room from its events, as of the server's `now`.
    ///
    /// Events are taken in time order (ties in the order given, which is the order the server
    /// stored them); an event whose id was already seen is ignored. For each person, the first join opens their time;
    /// later joins after leaving open it again (rejoining is allowed); pauses and resumes inside
    /// that time are subtracted; leaving closes it. Nothing before the room opened or after it
    /// ended counts.
    public static func summary(of room: FocusRoom, events: [FocusRoomEvent], now: Date) -> FocusRoomSummary {
        var seen = Set<UUID>()
        // Time order; events at the same instant keep the order they were stored in, as the server
        // returns them (its insertion sequence breaks the tie the same way).
        let ordered = events
            .filter { $0.roomID == room.id && seen.insert($0.id).inserted }
            .enumerated()
            .sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }
            .map(\.element)

        struct Running {
            var firstJoin: Date
            var lastLeave: Date?
            var openedAt: Date?
            var pausedAt: Date?
            var focused: TimeInterval = 0
        }
        var people: [UserID: Running] = [:]
        var order: [UserID] = []
        let roomOpens = room.startsAt
        let plannedEnd = room.plannedEnd

        func clamp(_ date: Date) -> Date {
            var value = max(date, roomOpens)
            if let plannedEnd {
                value = min(value, plannedEnd)
            }
            return value
        }

        func close(_ person: inout Running, at date: Date) {
            guard let opened = person.openedAt else { return }
            let end = clamp(date)
            let stop = person.pausedAt.map { min($0, end) } ?? end
            person.focused += max(0, stop.timeIntervalSince(clamp(opened)))
            person.openedAt = nil
            person.pausedAt = nil
        }

        for event in ordered {
            switch event.kind {
            case .join:
                if var person = people[event.userID] {
                    guard person.openedAt == nil else { continue }
                    person.openedAt = event.at
                    person.lastLeave = nil
                    people[event.userID] = person
                } else {
                    people[event.userID] = Running(firstJoin: event.at, openedAt: event.at)
                    order.append(event.userID)
                }
            case .pause:
                guard var person = people[event.userID], let opened = person.openedAt, person.pausedAt == nil else { continue }
                // Time focused so far is banked; the pause holds the rest.
                person.focused += max(0, clamp(event.at).timeIntervalSince(clamp(opened)))
                person.openedAt = event.at
                person.pausedAt = event.at
                people[event.userID] = person
            case .resume:
                guard var person = people[event.userID], person.openedAt != nil, person.pausedAt != nil else { continue }
                person.openedAt = event.at
                person.pausedAt = nil
                people[event.userID] = person
            case .leave:
                guard var person = people[event.userID], person.openedAt != nil else { continue }
                close(&person, at: event.at)
                person.lastLeave = event.at
                people[event.userID] = person
            }
        }

        // The room ends at its planned end, or once everyone who joined has left.
        let everyoneLeft = !people.isEmpty && people.values.allSatisfy { $0.openedAt == nil }
        let lastLeave = people.values.compactMap(\.lastLeave).max()
        var endedAt: Date?
        if let plannedEnd, now >= plannedEnd {
            endedAt = plannedEnd
        }
        if everyoneLeft, let lastLeave {
            endedAt = min(endedAt ?? lastLeave, lastLeave)
        }
        let horizon = endedAt ?? now

        let participants: [FocusParticipation] = order.compactMap { user in
            guard var person = people[user] else { return nil }
            let stillIn = person.openedAt != nil
            let state: FocusParticipation.State = if !stillIn || endedAt != nil {
                .left
            } else {
                person.pausedAt == nil ? .focusing : .paused
            }
            if stillIn {
                close(&person, at: horizon)
            }
            return FocusParticipation(
                userID: user,
                joinedAt: person.firstJoin,
                leftAt: state == .left ? (person.lastLeave ?? endedAt) : nil,
                state: state,
                focusedSeconds: min(maximumSeconds, person.focused)
            )
        }
        return FocusRoomSummary(room: room, participants: participants, endedAt: endedAt)
    }

    /// The progress entry a participant's time logs to their own goal. Its identifier comes from
    /// the room and the person, so logging again (a retry, a second device, the summary shown
    /// twice) replaces the same entry instead of adding to the goal again.
    public static func entry(
        for participation: FocusParticipation,
        in room: FocusRoom,
        goal: GoalID,
        endedAt: Date
    ) -> ProgressEntry? {
        guard participation.focusedSeconds >= minimumLoggedSeconds else { return nil }
        return ProgressEntry(
            id: ProgressEntryID(StableID.uuid("focus-room|\(room.id)|\(participation.userID)")),
            goalID: goal,
            value: participation.focusedSeconds.rounded(),
            recordedAt: participation.leftAt ?? endedAt,
            source: .timer,
            note: "Shared focus"
        )
    }
}

/// Where rooms and their events are kept. On the device in development; with a backend, the
/// server stamps every event's time and checks who may join.
public protocol FocusRoomRepository: Sendable {
    /// Rooms the viewer may see: their own, and open rooms they're allowed to join.
    func rooms(visibleTo viewer: UserID, now: Date) async throws -> [FocusRoomSummary]
    func room(_ id: FocusRoomID, viewer: UserID, now: Date) async throws -> FocusRoomSummary
    /// Opens a room with the host already in it.
    func open(_ room: FocusRoom, intent: FocusIntent, viewer: UserID, now: Date) async throws -> FocusRoomSummary
    func join(_ id: FocusRoomID, intent: FocusIntent, viewer: UserID, eventID: UUID, now: Date) async throws -> FocusRoomSummary
    /// Pause, resume or leave. Sending the same event id again changes nothing.
    func record(_ kind: FocusRoomEvent.Kind, in id: FocusRoomID, viewer: UserID, eventID: UUID, now: Date) async throws -> FocusRoomSummary
    /// What each participant chose to share. Goal links are returned only for the viewer.
    func intents(in id: FocusRoomID, viewer: UserID) async throws -> [UserID: FocusIntent]
}
