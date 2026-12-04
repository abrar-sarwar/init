import Foundation
import InItConfiguration
import InItCore
import Supabase

/// A friend's profile details through `friend_profile_details` (migration 0035). The server answers only for an accepted
/// friend of the signed-in user who is not blocked either way, and returns `null` otherwise.
public struct SupabaseFriendProfileDetailsRepository: FriendProfileDetailsRepository {
    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    public func details(of friend: UserID, viewer: UserID) async throws -> FriendProfileDetails? {
        let session = try await client.auth.session
        guard session.user.id == viewer.rawValue else { throw RepositoryError.unauthorized }
        let api = PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
        let response = try await api.rpc(Self.function, params: Self.parameters(friend: friend)).execute()
        guard client.auth.currentUser?.id == viewer.rawValue else { throw RepositoryError.unauthorized }
        return try Self.decode(response.data)
    }

    /// The function in migration 0035 and its one argument, `friend uuid`.
    static let function = "friend_profile_details"

    static func parameters(friend: UserID) -> [String: String] {
        ["friend": friend.description]
    }

    /// `null` (not a friend, or blocked) is `nil`, not an error.
    static func decode(_ data: Data) throws -> FriendProfileDetails? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let precise = ISO8601DateFormatter()
            precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = precise.date(from: text) ?? ISO8601DateFormatter().date(from: text) {
                return date
            }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(text)"))
        }
        return try decoder.decode(FriendProfileDetails?.self, from: data)
    }
}
