import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Blocks on Supabase (`user_blocks`, migration 0003). The server applies them everywhere one
/// person could see another: friends, presence, focus rooms, pods and profiles.
///
/// A person can only read the blocks they made, never who blocked them: `hidden(from:)` returns
/// the people the viewer blocked, and the server leaves out the rest without saying so. A copy is
/// kept on the device so screens can hide people at once, even offline.
public actor SupabaseBlockRepository: BlockRepository {
    private struct Row: Codable {
        let blocker_id: UUID
        let blocked_id: UUID
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration
    private let local: any BlockRepository

    public init(client: SupabaseClient, configuration: SupabaseConfiguration, local: any BlockRepository) {
        self.client = client
        self.configuration = configuration
        self.local = local
    }

    public func hidden(from userID: UserID) async -> Set<UserID> {
        var result = await local.hidden(from: userID)
        if let api = try? await database(userID),
           let rows: [Row] = try? await api.from("user_blocks").select("blocker_id,blocked_id").eq("blocker_id", value: userID.description)
               .execute().value {
            result.formUnion(rows.map { UserID($0.blocked_id) })
        }
        return result
    }

    public func isBlocked(_ user: UserID, by blocker: UserID) async -> Bool {
        if await local.isBlocked(user, by: blocker) {
            return true
        }
        return await remoteBlocked(user, by: blocker)
    }

    private func remoteBlocked(_ user: UserID, by blocker: UserID) async -> Bool {
        guard let api = try? await database(blocker),
              let rows: [Row] = try? await api.from("user_blocks").select("blocker_id,blocked_id")
                  .eq("blocker_id", value: blocker.description).eq("blocked_id", value: user.description).execute().value
        else { return false }
        return !rows.isEmpty
    }

    public func setBlocked(_ isBlocked: Bool, user: UserID, by blocker: UserID) async {
        await local.setBlocked(isBlocked, user: user, by: blocker)
        guard let api = try? await database(blocker) else { return }
        if isBlocked {
            _ = try? await api.from("user_blocks").upsert(
                Row(blocker_id: blocker.rawValue, blocked_id: user.rawValue),
                ignoreDuplicates: true
            )
            .execute()
        } else {
            _ = try? await api.from("user_blocks").delete().eq("blocker_id", value: blocker.description).eq(
                "blocked_id",
                value: user.description
            )
            .execute()
        }
    }

    /// One row of `my_blocked_people()` (migration 0033): the caller's own blocks, with handle and display name.
    struct BlockedPersonRow: Decodable, Equatable {
        let blockedID: UUID
        let handle: String?
        let displayName: String?
        let blockedAt: Date?

        enum CodingKeys: String, CodingKey {
            case blockedID = "blocked_id"
            case handle
            case displayName = "display_name"
            case blockedAt = "blocked_at"
        }

        var person: BlockedPerson {
            BlockedPerson(id: UserID(blockedID), handle: handle, displayName: displayName, blockedAt: blockedAt)
        }
    }

    static func decodeBlockedPeople(_ data: Data) throws -> [BlockedPerson] {
        try SupabaseRPC.decoder().decode([BlockedPersonRow].self, from: data).map(\.person)
    }

    /// The caller's own blocks with names, from `my_blocked_people()`. Blocks made on this device and not yet on the
    /// server are added without a name. If the function is not there (0033 not deployed) or the call fails, the
    /// list falls back to the blocks the server returns without names.
    public func blockedPeople(by blocker: UserID) async -> [BlockedPerson] {
        var people: [BlockedPerson] = []
        if let api = try? await database(blocker),
           let data = try? await api.rpc("my_blocked_people").execute().data,
           let rows = try? Self.decodeBlockedPeople(data) {
            people = rows
        } else {
            var ids: [UserID] = []
            for id in await hidden(from: blocker) where await isBlocked(id, by: blocker) {
                ids.append(id)
            }
            return ids.map { BlockedPerson(id: $0) }
        }
        let known = Set(people.map(\.id))
        for local in await local.blockedPeople(by: blocker) where !known.contains(local.id) {
            people.append(local)
        }
        return people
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
