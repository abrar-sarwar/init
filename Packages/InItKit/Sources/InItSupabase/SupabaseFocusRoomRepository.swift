import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Shared focus rooms on Supabase (migration 0011). The server stamps every event's time and
/// decides who may join; this turns its events into each person's time with `FocusRoomRules`, the
/// same rules the tests pin. A participant's goal link never leaves the device: it is kept here,
/// per room, for the signed-in account only.
public actor SupabaseFocusRoomRepository: FocusRoomRepository {
    private struct RoomRow: Decodable {
        let id: UUID
        let hostID: UUID
        let title: String
        let access: String
        let circleID: UUID?
        let startsAt: Date
        let plannedSeconds: Int?
        let createdAt: Date
        let isOpen: Bool
    }

    private struct EventRow: Decodable {
        let id: UUID
        let roomID: UUID
        let userID: UUID
        let kind: String
        let at: Date
    }

    private struct NoteRow: Decodable {
        let userID: UUID
        let sharedNote: String?
    }

    struct OpenParameters: Encodable {
        let room_id: UUID
        let room_title: String
        let room_access: String
        let room_circle: UUID?
        let invitees: [UUID]?
        let starts_in_seconds: Int
        let planned: Int?
        let note: String?

        /// PostgREST picks a function by the keys sent, and synthesized Encodable leaves nil out:
        /// write every key, nil as null, or the call matches no function.
        private enum CodingKeys: String,
            CodingKey { case room_id, room_title, room_access, room_circle, invitees, starts_in_seconds, planned, note }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(room_id, forKey: .room_id)
            try container.encode(room_title, forKey: .room_title)
            try container.encode(room_access, forKey: .room_access)
            try container.encode(room_circle, forKey: .room_circle)
            try container.encode(invitees, forKey: .invitees)
            try container.encode(starts_in_seconds, forKey: .starts_in_seconds)
            try container.encode(planned, forKey: .planned)
            try container.encode(note, forKey: .note)
        }
    }

    struct EventParameters: Encodable {
        let target: UUID
        let event_kind: String
        let event_id: UUID
        let note: String?

        /// PostgREST picks a function by the keys sent, and synthesized Encodable leaves nil out:
        /// write every key, nil as null, or the call matches no function.
        private enum CodingKeys: String, CodingKey { case target, event_kind, event_id, note }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(target, forKey: .target)
            try container.encode(event_kind, forKey: .event_kind)
            try container.encode(event_id, forKey: .event_id)
            try container.encode(note, forKey: .note)
        }
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration
    /// room → the viewer's own goal link. Device-local by design.
    private var goalLinks: [String: GoalID] = [:]

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let full = ISO8601DateFormatter()
            full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let plain = ISO8601DateFormatter()
            if let date = full.date(from: text) ?? plain.date(from: text) {
                return date
            }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unreadable date \(text)"))
        }
        return decoder
    }

    private func room(_ row: RoomRow) -> FocusRoom {
        let access: FocusRoomAccess = switch row.access {
        case "friends": .friends
        case "circle": row.circleID.map { .circle(CircleID($0)) } ?? .solo
        // Who was invited is the host's business; the list itself is not sent to anyone.
        case "invited": .invited([])
        default: .solo
        }
        return FocusRoom(
            id: FocusRoomID(row.id), hostID: UserID(row.hostID), title: row.title, access: access, startsAt: row.startsAt,
            plannedSeconds: row.plannedSeconds.map(TimeInterval.init), createdAt: row.createdAt
        )
    }

    private func events(_ id: FocusRoomID, api: PostgrestClient) async throws -> [FocusRoomEvent] {
        let data = try await api.rpc("list_focus_room_events", params: ["target": id.rawValue]).execute().data
        return try decoder().decode([EventRow].self, from: data).compactMap { row in
            FocusRoomEvent.Kind(rawValue: row.kind).map {
                FocusRoomEvent(id: row.id, roomID: FocusRoomID(row.roomID), userID: UserID(row.userID), kind: $0, at: row.at)
            }
        }
    }

    public func rooms(visibleTo viewer: UserID, now: Date) async throws -> [FocusRoomSummary] {
        let api = try await database(viewer)
        let data = try await api.rpc("list_focus_rooms").execute().data
        let rows = try decoder().decode([RoomRow].self, from: data)
        var result: [FocusRoomSummary] = []
        for row in rows {
            let room = room(row)
            try await result.append(FocusRoomRules.summary(of: room, events: events(room.id, api: api), now: now))
        }
        try verify(viewer)
        return result
    }

    public func room(_ id: FocusRoomID, viewer: UserID, now: Date) async throws -> FocusRoomSummary {
        guard let found = try await rooms(visibleTo: viewer, now: now).first(where: { $0.room.id == id }) else {
            throw FocusRoomError.notAllowed
        }
        return found
    }

    public func open(_ room: FocusRoom, intent: FocusIntent, viewer: UserID, now: Date) async throws -> FocusRoomSummary {
        guard room.hostID == viewer else { throw FocusRoomError.notAllowed }
        let api = try await database(viewer)
        let (access, circle, invitees): (String, UUID?, [UUID]?) = switch room.access {
        case .solo: ("solo", nil, nil)
        case .friends: ("friends", nil, nil)
        case let .circle(id): ("circle", id.rawValue, nil)
        case let .invited(people): ("invited", nil, people.map(\.rawValue))
        }
        let opened: Bool = try await api.rpc("open_focus_room", params: OpenParameters(
            room_id: room.id.rawValue, room_title: room.title, room_access: access, room_circle: circle, invitees: invitees,
            starts_in_seconds: max(0, Int(room.startsAt.timeIntervalSince(now).rounded())),
            planned: room.plannedSeconds.map { Int($0.rounded()) }, note: intent.sharedNote
        )).execute().value
        try verify(viewer)
        guard opened else { throw FocusRoomError.notAllowed }
        goalLinks[room.id.description] = intent.goalID
        return try await self.room(room.id, viewer: viewer, now: now)
    }

    public func join(_ id: FocusRoomID, intent: FocusIntent, viewer: UserID, eventID: UUID, now: Date) async throws -> FocusRoomSummary {
        try await send(.join, in: id, viewer: viewer, eventID: eventID, note: intent.sharedNote)
        goalLinks[id.description] = intent.goalID
        return try await room(id, viewer: viewer, now: now)
    }

    public func record(
        _ kind: FocusRoomEvent.Kind,
        in id: FocusRoomID,
        viewer: UserID,
        eventID: UUID,
        now: Date
    ) async throws -> FocusRoomSummary {
        try await send(kind, in: id, viewer: viewer, eventID: eventID, note: nil)
        return try await room(id, viewer: viewer, now: now)
    }

    private func send(_ kind: FocusRoomEvent.Kind, in id: FocusRoomID, viewer: UserID, eventID: UUID, note: String?) async throws {
        let api = try await database(viewer)
        let accepted: Bool = try await api.rpc("focus_room_event", params: EventParameters(
            target: id.rawValue, event_kind: kind.rawValue, event_id: eventID, note: note
        )).execute().value
        try verify(viewer)
        guard accepted else { throw kind == .join ? FocusRoomError.notAllowed : FocusRoomError.notInRoom }
    }

    public func intents(in id: FocusRoomID, viewer: UserID) async throws -> [UserID: FocusIntent] {
        let api = try await database(viewer)
        let data = try await api.rpc("list_focus_room_notes", params: ["target": id.rawValue]).execute().data
        let rows = try decoder().decode([NoteRow].self, from: data)
        try verify(viewer)
        var result: [UserID: FocusIntent] = [:]
        for row in rows {
            let user = UserID(row.userID)
            result[user] = FocusIntent(sharedNote: row.sharedNote, goalID: user == viewer ? goalLinks[id.description] : nil)
        }
        return result
    }

    private func verify(_ viewer: UserID) throws {
        guard client.auth.currentUser?.id == viewer.rawValue else { throw RepositoryError.unauthorized }
    }

    private func database(_ viewer: UserID) async throws -> PostgrestClient {
        let session = try await client.auth.session
        guard session.user.id == viewer.rawValue else { throw RepositoryError.unauthorized }
        return PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }
}
