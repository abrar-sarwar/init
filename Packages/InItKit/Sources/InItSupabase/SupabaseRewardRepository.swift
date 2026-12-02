import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Rewards on Supabase (migration 0018). The device asks the server to confirm an achievement-sourced
/// reward; the server checks its own `user_achievements` and the reward catalog and answers
/// `granted`, `already` or `rejected`. It never takes the client's word for it, and it has no function
/// that accepts consistency days or growth (those are derived from data that stays on the device).
public struct SupabaseRewardRepository: RewardRemoteSyncing {
    struct ClaimParameters: Encodable, Equatable {
        let reward: String
        let grant_key: String
    }

    struct CircleClaimParameters: Encodable, Equatable {
        let target_circle: String
        let circle_achievement: String
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    // MARK: Mapping (pure, tested)

    static func parameters(rewardID: String, grantKey: String) -> ClaimParameters {
        ClaimParameters(reward: rewardID, grant_key: grantKey)
    }

    static func circleParameters(circleID: CircleID, achievementID: AchievementID) -> CircleClaimParameters {
        CircleClaimParameters(target_circle: circleID.rawValue.uuidString.lowercased(), circle_achievement: achievementID.rawValue)
    }

    static func result(from status: String) -> RewardClaimResult {
        switch status {
        case "granted": .granted
        case "already": .alreadyGranted
        default: .rejected
        }
    }

    // MARK: RewardRemoteSyncing

    public func claim(rewardID: String, grantKey: String) async throws -> RewardClaimResult {
        let api = try await database()
        let status: String = try await api.rpc("claim_reward", params: Self.parameters(rewardID: rewardID, grantKey: grantKey))
            .execute().value
        return Self.result(from: status)
    }

    public func claimCircleMemberReward(circleID: CircleID, achievementID: AchievementID) async throws -> RewardClaimResult {
        let api = try await database()
        let status: String = try await api
            .rpc("claim_circle_member_reward", params: Self.circleParameters(circleID: circleID, achievementID: achievementID))
            .execute().value
        return Self.result(from: status)
    }

    public func fetchOwned() async throws -> Set<String> {
        let api = try await database()
        let rewards: [String] = try await api.rpc("list_my_rewards").execute().value
        return Set(rewards)
    }

    private func database() async throws -> PostgrestClient {
        let session = try await client.auth.session
        return PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }
}
