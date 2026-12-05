import Foundation
import InItConfiguration
import InItCore
import Supabase

/// The owner-only server copy of personal goals and check-ins (migration 0041, ADR 0039). Each goal and each
/// check-in is stored whole, as the app's own JSON, in rows only its owner can read or write (row-level security).
/// Nothing here is shared with anyone; sharing goes through goal signals, commitments and circles as before.
public struct SupabaseGoalBackup: GoalRemoteBackup {
    static let goalsTable = "personal_goal_documents"
    static let entriesTable = "personal_progress_documents"
    static let pageSize = 500

    struct GoalRow: Codable {
        let owner_id: UUID
        let goal_id: UUID
        let payload: String
        let deleted: Bool
    }

    struct EntryRow: Codable {
        let owner_id: UUID
        let entry_id: UUID
        let goal_id: UUID
        let payload: String
        let deleted: Bool
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    /// Exact round trip of the app's own types: dates as seconds, sorted keys.
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    static func goalRows(owner: UserID, goals: [Goal], deleted: [GoalID]) throws -> [GoalRow] {
        let encoder = encoder()
        var rows = try goals.map { goal in
            try GoalRow(
                owner_id: owner.rawValue, goal_id: goal.id.rawValue,
                payload: String(decoding: encoder.encode(goal), as: UTF8.self), deleted: false
            )
        }
        rows += deleted.map { GoalRow(owner_id: owner.rawValue, goal_id: $0.rawValue, payload: "{}", deleted: true) }
        return rows
    }

    static func entryRows(owner: UserID, entries: [ProgressEntry], deleted: [ProgressEntryID: GoalID]) throws -> [EntryRow] {
        let encoder = encoder()
        // Health readings never leave the device, whatever the caller passed.
        var rows = try entries.filter(\.isShareable).map { entry in
            try EntryRow(
                owner_id: owner.rawValue, entry_id: entry.id.rawValue, goal_id: entry.goalID.rawValue,
                payload: String(decoding: encoder.encode(entry), as: UTF8.self), deleted: false
            )
        }
        rows += deleted.map { EntryRow(
            owner_id: owner.rawValue,
            entry_id: $0.key.rawValue,
            goal_id: $0.value.rawValue,
            payload: "{}",
            deleted: true
        ) }
        return rows
    }

    static func snapshot(goalRows: [GoalRow], entryRows: [EntryRow], owner: UserID) -> GoalBackupSnapshot {
        let decoder = decoder()
        var snapshot = GoalBackupSnapshot()
        for row in goalRows where row.owner_id == owner.rawValue {
            if row.deleted {
                snapshot.deletedGoalIDs.insert(GoalID(row.goal_id))
            } else if let goal = try? decoder.decode(Goal.self, from: Data(row.payload.utf8)), goal.ownerID == owner {
                snapshot.goals.append(goal)
            }
        }
        for row in entryRows where row.owner_id == owner.rawValue {
            if row.deleted {
                snapshot.deletedEntryIDs.insert(ProgressEntryID(row.entry_id))
            } else if let entry = try? decoder.decode(ProgressEntry.self, from: Data(row.payload.utf8)), entry.isShareable {
                snapshot.entries.append(entry)
            }
        }
        return snapshot
    }

    public func fetch(owner: UserID) async throws -> GoalBackupSnapshot {
        let api = try await database(owner)
        let goals: [GoalRow] = try await page { from, to in
            try await api.from(Self.goalsTable).select("owner_id,goal_id,payload,deleted")
                .eq("owner_id", value: owner.description).order("goal_id").range(from: from, to: to).execute().value
        }
        let entries: [EntryRow] = try await page { from, to in
            try await api.from(Self.entriesTable).select("owner_id,entry_id,goal_id,payload,deleted")
                .eq("owner_id", value: owner.description).order("entry_id").range(from: from, to: to).execute().value
        }
        return Self.snapshot(goalRows: goals, entryRows: entries, owner: owner)
    }

    public func push(
        owner: UserID,
        goals: [Goal],
        deletedGoalIDs: [GoalID],
        entries: [ProgressEntry],
        deletedEntries: [ProgressEntryID: GoalID]
    ) async throws {
        let api = try await database(owner)
        let goalRows = try Self.goalRows(owner: owner, goals: goals, deleted: deletedGoalIDs)
        let entryRows = try Self.entryRows(owner: owner, entries: entries, deleted: deletedEntries)
        // Goals first, so a check-in never arrives for a goal the server hasn't seen.
        for chunk in goalRows.chunked(Self.pageSize) {
            try await api.from(Self.goalsTable).upsert(chunk, onConflict: "owner_id,goal_id", returning: .minimal).execute()
        }
        for chunk in entryRows.chunked(Self.pageSize) {
            try await api.from(Self.entriesTable).upsert(chunk, onConflict: "owner_id,entry_id", returning: .minimal).execute()
        }
    }

    private func page<Row>(_ load: (Int, Int) async throws -> [Row]) async throws -> [Row] {
        var rows: [Row] = []
        var from = 0
        while true {
            let batch = try await load(from, from + Self.pageSize - 1)
            rows += batch
            guard batch.count == Self.pageSize else { return rows }
            from += Self.pageSize
        }
    }

    private func database(_ owner: UserID) async throws -> PostgrestClient {
        let session = try await client.auth.session
        guard session.user.id == owner.rawValue else { throw RepositoryError.unauthorized }
        return PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }
}

extension Array {
    fileprivate func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0 ..< Swift.min($0 + size, count)]) }
    }
}
