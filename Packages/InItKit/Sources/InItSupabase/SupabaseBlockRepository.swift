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
