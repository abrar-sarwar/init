import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Contact matching on Supabase (migration 0013). One authenticated request with the normalized
/// identifiers the person chose; the server stores none of them and returns public profiles only.
public struct SupabaseContactMatcher: ContactMatching {
    private struct Row: Decodable {
        let list: String
        let index: Int
        let id: UUID
        let handle: String
        let displayName: String
        let avatarURL: String?
        let relationship: String
    }

    private struct Settings: Decodable {
        let byEmail: Bool
        let byPhone: Bool
        let emailVerified: Bool
        let phoneVerified: Bool
    }

    private struct MatchParameters: Encodable {
        let emails: [String]
        let phones: [String]
    }

    private struct SettingsParameters: Encodable {
        let email_on: Bool
        let phone_on: Bool
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    public func match(
        emails: [String],
        phones: [String],
        viewer: UserID
    ) async throws -> [(list: String, index: Int, profile: FriendProfile, relationship: ContactMatch.Relationship)] {
        guard !emails.isEmpty || !phones.isEmpty else { return [] }
        let api = try await database(viewer)
        let rows: [Row]
        do {
            rows = try await api.rpc("match_contacts", params: MatchParameters(emails: emails, phones: phones)).execute().value
        } catch {
            let text = String(describing: error)
            if text.contains("54000") || text.contains("limited") {
                throw ContactDiscoveryError.rateLimited
            }
            if text.contains("22023") || text.contains("too many") {
                throw ContactDiscoveryError.tooMany
            }
            throw error
        }
        try verify(viewer)
        return rows.map { row in
            (
                row.list, row.index,
                FriendProfile(
                    id: UserID(row.id),
                    handle: row.handle,
                    displayName: row.displayName,
                    avatarURL: row.avatarURL.flatMap(URL.init(string:))
                ),
                ContactMatch.Relationship(rawValue: row.relationship) ?? .none
            )
        }
    }

    public func settings(viewer: UserID) async throws -> DiscoverySettings {
        let api = try await database(viewer)
        let rows: [Settings] = try await api.rpc("my_discovery_settings").execute().value
        try verify(viewer)
        guard let row = rows.first else { return DiscoverySettings() }
        return DiscoverySettings(
            byEmail: row.byEmail,
            byPhone: row.byPhone,
            emailVerified: row.emailVerified,
            phoneVerified: row.phoneVerified
        )
    }

    public func setDiscoverable(byEmail: Bool, byPhone: Bool, viewer: UserID) async throws {
        let api = try await database(viewer)
        let saved: Bool = try await api.rpc("set_discovery_settings", params: SettingsParameters(email_on: byEmail, phone_on: byPhone))
            .execute().value
        try verify(viewer)
        guard saved else { throw RepositoryError.unauthorized }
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
