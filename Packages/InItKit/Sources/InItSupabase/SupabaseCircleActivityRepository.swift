import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Circle activity on Supabase (migration 0016): events, reactions, encouragement, preferences, unread.
/// The server decides membership, blocks, caps and opt-outs; a `false` from it is surfaced as an error.
public struct SupabaseCircleActivityRepository: CircleActivityRepository {
    struct FeedRow: Decodable {
        let id: UUID
        let kind: String
        let actorID: UUID?
        let actorName: String?
        let occurredAt: Date
        let commitmentID: UUID?
        let title: String?
        let milestonePercent: Int?
        let achievementID: String?
        let idempotencyKey: String
        let reactions: [String: Int]
        let mine: [String]
    }

    private struct EncouragementRow: Decodable {
        let id: UUID
        let senderID: UUID
        let commitmentID: UUID?
        let preset: String
        let sentAt: Date
    }

    private struct PreferenceRow: Decodable {
        let level: String
        let hiddenKinds: [String]
        let unsharedKinds: [String]
    }

    private struct UnreadRow: Decodable {
        let circleID: UUID
        let unread: Int
    }

    private let rpc: SupabaseRPC

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        rpc = SupabaseRPC(client: client, configuration: configuration)
    }

    // MARK: Mapping

    static func kindName(_ kind: CircleActivityKind) -> String {
        SupabaseRPC.snake(kind.rawValue)
    }

    static func kind(_ name: String) -> CircleActivityKind? {
        CircleActivityKind(rawValue: SupabaseRPC.camel(name))
    }

    static func publishParameters(_ event: CircleActivityEvent) -> [String: RPCValue] {
        [
            "event_id": .string(event.id.uuidString),
            "circle": .string(event.circleID.rawValue.uuidString),
            "event_kind": .string(kindName(event.kind)),
            "event_key": .string(event.idempotencyKey),
            "event_commitment": .uuid(event.commitmentID?.rawValue),
            "event_title": .text(event.title),
            "event_milestone": event.milestonePercent.map(RPCValue.integer) ?? .null,
            "event_achievement": .text(event.achievementID),
            "event_occurred": .instant(event.occurredAt),
        ]
    }

    static func item(from row: FeedRow, circleID: CircleID) -> ActivityFeedItem? {
        guard let kind = kind(row.kind) else { return nil }
        let event = CircleActivityEvent(
            id: row.id, circleID: circleID, kind: kind, actorID: row.actorID.map(UserID.init), idempotencyKey: row.idempotencyKey,
            occurredAt: row.occurredAt, commitmentID: row.commitmentID.map(GroupCommitmentID.init), title: row.title,
            milestonePercent: row.milestonePercent, achievementID: row.achievementID
        )
        var counts: [ReactionKind: Int] = [:]
        for (name, count) in row.reactions {
            if let reaction = ReactionKind(rawValue: name) {
                counts[reaction] = count
            }
        }
        return ActivityFeedItem(
            event: event, actorName: row.actorName, reactionCounts: counts,
            viewerReactions: Set(row.mine.compactMap(ReactionKind.init(rawValue:)))
        )
    }

    // MARK: Protocol

    public func publish(_ event: CircleActivityEvent, viewer: UserID) async throws -> Bool {
        if let actor = event.actorID, actor != viewer {
            throw GroupCommitmentError.notAllowed
        }
        return try await rpc.flag("publish_circle_activity", Self.publishParameters(event), viewer: viewer)
    }

    public func feed(circleID: CircleID, viewer: UserID, limit: Int) async throws -> [ActivityFeedItem] {
        let rows: [FeedRow] = try await rpc.rows("list_circle_activity", [
            "for_circle": .string(circleID.rawValue.uuidString), "max_rows": .integer(limit),
        ], viewer: viewer)
        return rows.compactMap { Self.item(from: $0, circleID: circleID) }
    }

    public func setReaction(_ kind: ReactionKind, on eventID: UUID, in circleID: CircleID, isOn: Bool, viewer: UserID) async throws {
        let done = try await rpc.flag("react_to_event", [
            "event_ref": .string(eventID.uuidString), "reaction_kind": .string(kind.rawValue), "turned_on": .bool(isOn),
        ], viewer: viewer)
        // The server answers false for a daily limit, your own event, or an event you can't see.
        guard done else { throw isOn ? GroupCommitmentError.rateLimited : GroupCommitmentError.notAllowed }
    }

    public func encourage(
        _ preset: EncouragementPreset,
        to recipient: UserID,
        in circleID: CircleID,
        commitmentID: GroupCommitmentID?,
        viewer: UserID
    ) async throws {
        let done = try await rpc.flag("send_encouragement", [
            "for_circle": .string(circleID.rawValue.uuidString), "recipient": .string(recipient.rawValue.uuidString),
            "for_commitment": .uuid(commitmentID?.rawValue), "preset_name": .string(SupabaseRPC.snake(preset.rawValue)),
        ], viewer: viewer)
        guard done else { throw GroupCommitmentError.rateLimited }
    }

    public func encouragementsReceived(in circleID: CircleID, viewer: UserID) async throws -> [Encouragement] {
        let rows: [EncouragementRow] = try await rpc.rows(
            "list_encouragements",
            ["for_circle": .string(circleID.rawValue.uuidString)],
            viewer: viewer
        )
        return rows.compactMap { row in
            EncouragementPreset(rawValue: SupabaseRPC.camel(row.preset)).map {
                Encouragement(
                    id: row.id, circleID: circleID, senderID: UserID(row.senderID), recipientID: viewer,
                    commitmentID: row.commitmentID.map(GroupCommitmentID.init), preset: $0, sentAt: row.sentAt
                )
            }
        }
    }

    public func preference(for circleID: CircleID, viewer: UserID) async throws -> CircleNotificationPreference {
        let rows: [PreferenceRow] = try await rpc.rows(
            "get_circle_preferences",
            ["for_circle": .string(circleID.rawValue.uuidString)],
            viewer: viewer
        )
        guard let row = rows.first else { throw GroupCommitmentError.notAllowed }
        return CircleNotificationPreference(
            circleID: circleID,
            level: NotificationLevel(rawValue: SupabaseRPC.camel(row.level)) ?? .mentionsAndMilestones,
            hiddenKinds: Set(row.hiddenKinds.compactMap(Self.kind)),
            unsharedKinds: Set(row.unsharedKinds.compactMap(Self.kind))
        )
    }

    public func setPreference(_ preference: CircleNotificationPreference, viewer: UserID) async throws {
        let done = try await rpc.flag("set_circle_preferences", [
            "for_circle": .string(preference.circleID.rawValue.uuidString),
            "new_level": .string(SupabaseRPC.snake(preference.level.rawValue)),
            "new_hidden": .strings(preference.hiddenKinds.map(Self.kindName).sorted()),
            "new_unshared": .strings(preference.unsharedKinds.map(Self.kindName).sorted()),
        ], viewer: viewer)
        guard done else { throw GroupCommitmentError.notAllowed }
    }

    public func markRead(circleID: CircleID, viewer: UserID) async throws {
        let done = try await rpc.flag("mark_circle_read", ["for_circle": .string(circleID.rawValue.uuidString)], viewer: viewer)
        guard done else { throw GroupCommitmentError.notAllowed }
    }

    public func unreadCounts(viewer: UserID) async throws -> [CircleID: Int] {
        let rows: [UnreadRow] = try await rpc.rows("circle_unread_counts", [:], viewer: viewer)
        return Dictionary(rows.map { (CircleID($0.circleID), $0.unread) }, uniquingKeysWith: { first, _ in first })
    }
}
