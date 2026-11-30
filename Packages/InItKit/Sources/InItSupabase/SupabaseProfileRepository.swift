import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Own-profile writes and public profile reads use separate server projections.
public actor SupabaseProfileRepository: ProfileRepository {
    private struct PublicProfile: Decodable {
        let id: UserID
        let handle: String
        let displayName: String
        let bio: String?
        let avatarURL: URL?
        let bannerURL: URL?

        var profile: UserProfile {
            UserProfile(id: id, handle: handle, displayName: displayName, bio: bio, avatarURL: avatarURL, bannerURL: bannerURL)
        }
    }

    private struct SaveParameters: Encodable {
        let descriptor: UserProfile
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration
    private var ownProfile: UserProfile?

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    public func profile(for userID: UserID) async throws -> UserProfile {
        guard let profile = try await profiles(for: [userID]).first else {
            throw RepositoryError.notFound
        }
        return profile
    }

    public func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
        guard !userIDs.isEmpty else { return [] }
        let session = try await client.auth.session
        let viewer = UserID(session.user.id)
        let api = database(for: session)
        var profiles: [UserProfile] = []
        let peers = Set(userIDs).subtracting([viewer])
        if !peers.isEmpty {
            let rows: [PublicProfile] = try await api.from("public_profiles")
                .select("id,handle,displayName:display_name,bio,avatarURL:avatar_url,bannerURL:banner_url")
                .in("id", values: peers.map(\.description))
                .execute().value
            profiles = rows.map(\.profile)
        }
        if userIDs.contains(viewer) {
            do {
                let rows: [UserProfile] = try await api.from("profiles")
                    .select(
                        "id,handle,displayName:display_name,bio,avatarURL:avatar_url,bannerURL:banner_url," +
                            "themeID:theme_id,interests,participation,onboardingCompletedAt:onboarding_completed_at," +
                            "miloAppearance:milo_appearance,showsMiloToOthers:shows_milo_to_others,joinedAt:joined_at"
                    )
                    .eq("id", value: viewer.description)
                    .execute().value
                try verifyViewer(viewer)
                ownProfile = rows.first
            } catch let error as URLError {
                // Peer rows must always be reauthorized. Only the account owner's own row can fall back.
                try verifyViewer(viewer)
                guard ownProfile?.id == viewer else { throw error }
            }
            if let ownProfile, ownProfile.id == viewer {
                profiles.append(ownProfile)
            }
        }
        try verifyViewer(viewer)
        return profiles
    }

    public func update(_ profile: UserProfile) async throws {
        let session = try await client.auth.session
        guard profile.id.rawValue == session.user.id else { throw RepositoryError.unauthorized }
        let saved: Bool = try await database(for: session)
            .rpc("save_own_profile", params: SaveParameters(descriptor: profile)).execute().value
        guard saved else { throw RepositoryError.notFound }
        try verifyViewer(profile.id)
        ownProfile = profile
    }

    public func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
        let session = try await client.auth.session
        let viewer = UserID(session.user.id)
        guard userID == nil || userID == viewer else { throw RepositoryError.unauthorized }
        let available: Bool = try await database(for: session)
            .rpc("profile_handle_available", params: ["candidate": handle]).execute().value
        try verifyViewer(viewer)
        return available
    }

    private func verifyViewer(_ viewer: UserID) throws {
        guard client.auth.currentUser?.id == viewer.rawValue else { throw RepositoryError.unauthorized }
    }

    private func database(for session: Session) -> PostgrestClient {
        // Pin the token so a concurrent account switch cannot change the request's identity.
        PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }
}
