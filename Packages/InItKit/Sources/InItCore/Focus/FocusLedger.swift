import Foundation

/// Rooms, their events and what each participant shared, as one value.
public struct FocusBook: Sendable, Codable, Hashable {
    public var schemaVersion = 1
    public var rooms: [FocusRoom] = []
    public var events: [FocusRoomEvent] = []
    /// "room|user" → intent.
    public var intents: [String: FocusIntent] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case rooms
        case events
        case intents
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        rooms = try c.decodeIfPresent([FocusRoom].self, forKey: .rooms) ?? []
        events = try c.decodeIfPresent([FocusRoomEvent].self, forKey: .events) ?? []
        intents = try c.decodeIfPresent([String: FocusIntent].self, forKey: .intents) ?? [:]
    }

    static func intentKey(_ room: FocusRoomID, _ user: UserID) -> String {
        "\(room)|\(user)"
    }
}

/// The on-device `FocusRoomRepository`. Who may see and join is decided by `access`, backed by the
/// friends, circles and blocks stores; with a backend the server makes the same decisions.
///
/// ⚠️ On a single device this cannot show other people's live rooms: they are only as current as
/// what this device knows. Multiplayer focus needs the backend.
public actor FocusLedger: FocusRoomRepository {
    public struct Access: Sendable {
        public let isFriend: Bool
        public let isCircleMember: Bool
        public let isBlocked: Bool

        public init(isFriend: Bool, isCircleMember: Bool, isBlocked: Bool) {
            self.isFriend = isFriend
            self.isCircleMember = isCircleMember
            self.isBlocked = isBlocked
        }
    }

    /// (viewer, room) → what the viewer is to the room's host and circle.
    public typealias AccessProvider = @Sendable (UserID, FocusRoom) async -> Access

    private var book: FocusBook?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        book = nil
    }

    private let load: @Sendable () async -> FocusBook?
    private let save: @Sendable (FocusBook) async -> Void
    private let saves = SerialGate()
    private let access: AccessProvider

    public init(
        access: @escaping AccessProvider,
        load: @escaping @Sendable () async -> FocusBook? = { nil },
        save: @escaping @Sendable (FocusBook) async -> Void = { _ in }
    ) {
        self.access = access
        self.load = load
        self.save = save
    }

    private func current() async -> FocusBook {
        if let book {
            return book
        }
        let stored = await load() ?? FocusBook()
        if let book {
            return book
        }
        book = stored
        return stored
    }

    private func commit(_ value: FocusBook) async {
        book = value
        let save = save
        await saves.run { await save(value) }
    }

    private func summary(_ room: FocusRoom, _ book: FocusBook, now: Date) -> FocusRoomSummary {
        FocusRoomRules.summary(of: room, events: book.events.filter { $0.roomID == room.id }, now: now)
    }

    private func mayJoin(_ room: FocusRoom, viewer: UserID) async -> Bool {
        if room.hostID == viewer {
            return true
        }
        let what = await access(viewer, room)
        return FocusRoomRules.canJoin(
            room, user: viewer, isFriendOfHost: what.isFriend, isCircleMember: what.isCircleMember, isBlockedWithHost: what.isBlocked
        )
    }

    public func rooms(visibleTo viewer: UserID, now: Date) async throws -> [FocusRoomSummary] {
        let value = await current()
        var result: [FocusRoomSummary] = []
        for room in value.rooms {
            let summary = summary(room, value, now: now)
            let isIn = summary.participation(of: viewer) != nil
            if room.hostID == viewer || isIn {
                result.append(summary)
            } else if summary.isOpen, await mayJoin(room, viewer: viewer) {
                result.append(summary)
            }
        }
        return result.sorted { ($0.isOpen ? 0 : 1, $0.room.startsAt) < ($1.isOpen ? 0 : 1, $1.room.startsAt) }
    }

    public func room(_ id: FocusRoomID, viewer: UserID, now: Date) async throws -> FocusRoomSummary {
        let value = await current()
        guard let room = value.rooms.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        let summary = summary(room, value, now: now)
        if summary.participation(of: viewer) == nil {
            guard await mayJoin(room, viewer: viewer) else { throw FocusRoomError.notAllowed }
        }
        return summary
    }

    public func open(_ room: FocusRoom, intent: FocusIntent, viewer: UserID, now: Date) async throws -> FocusRoomSummary {
        guard room.hostID == viewer else { throw FocusRoomError.notAllowed }
        var value = await current()
        if let existing = value.rooms.first(where: { $0.id == room.id }) {
            return summary(existing, value, now: now)
        }
        // The room opens now unless it was scheduled for later; it never opens in the past.
        let opened = FocusRoom(
            id: room.id, hostID: room.hostID, title: room.title, access: room.access, startsAt: max(room.startsAt, now),
            plannedSeconds: room.plannedSeconds, pomodoro: room.pomodoro, recurrence: room.recurrence, createdAt: now
        )
        value.rooms.append(opened)
        value.intents[FocusBook.intentKey(opened.id, viewer)] = intent
        if opened.startsAt <= now {
            value.events.append(FocusRoomEvent(
                id: StableID.uuid("open|\(opened.id)"), roomID: opened.id, userID: viewer, kind: .join, at: now
            ))
        }
        await commit(value)
        return summary(opened, value, now: now)
    }

    public func join(_ id: FocusRoomID, intent: FocusIntent, viewer: UserID, eventID: UUID, now: Date) async throws -> FocusRoomSummary {
        var value = await current()
        guard let room = value.rooms.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        if value.events.contains(where: { $0.id == eventID }) {
            return summary(room, value, now: now)
        }
        guard await mayJoin(room, viewer: viewer) else { throw FocusRoomError.notAllowed }
        guard now >= room.startsAt else { throw FocusRoomError.notStarted }
        let before = summary(room, value, now: now)
        guard before.isOpen else { throw FocusRoomError.ended }
        if before.participation(of: viewer)?.state != .left, before.participation(of: viewer) != nil {
            return before
        }
        guard before.presentCount < FocusRoomRules.maximumParticipants else { throw FocusRoomError.full }
        value.events.append(FocusRoomEvent(id: eventID, roomID: id, userID: viewer, kind: .join, at: now))
        value.intents[FocusBook.intentKey(id, viewer)] = intent
        await commit(value)
        return summary(room, value, now: now)
    }

    public func record(
        _ kind: FocusRoomEvent.Kind,
        in id: FocusRoomID,
        viewer: UserID,
        eventID: UUID,
        now: Date
    ) async throws -> FocusRoomSummary {
        var value = await current()
        guard let room = value.rooms.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        if value.events.contains(where: { $0.id == eventID }) {
            return summary(room, value, now: now)
        }
        guard kind != .join else {
            return try await join(
                id,
                intent: value.intents[FocusBook.intentKey(id, viewer)] ?? FocusIntent(),
                viewer: viewer,
                eventID: eventID,
                now: now
            )
        }
        guard let participation = summary(room, value, now: now).participation(of: viewer), participation.state != .left else {
            throw FocusRoomError.notInRoom
        }
        value.events.append(FocusRoomEvent(id: eventID, roomID: id, userID: viewer, kind: kind, at: now))
        await commit(value)
        return summary(room, value, now: now)
    }

    public func intents(in id: FocusRoomID, viewer: UserID) async throws -> [UserID: FocusIntent] {
        let value = await current()
        guard let room = value.rooms.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        let people = summary(room, value, now: .distantFuture).participants.map(\.userID)
        guard people.contains(viewer) || room.hostID == viewer else { throw FocusRoomError.notAllowed }
        var result: [UserID: FocusIntent] = [:]
        for user in people {
            guard var intent = value.intents[FocusBook.intentKey(id, user)] else { continue }
            if user != viewer {
                // Another person's goal link is theirs alone.
                intent.goalID = nil
            }
            result[user] = intent
        }
        return result
    }
}
