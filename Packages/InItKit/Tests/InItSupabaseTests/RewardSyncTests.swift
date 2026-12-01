import Foundation
import Testing
@testable import InItCore
@testable import InItSupabase

@Suite("Reward sync encoding")
struct RewardSyncTests {
    @Test("A claim is sent as the reward id and the grant key, nothing else")
    func claimParameters() throws {
        let reward = try #require(RewardCatalog.standard.definition("hat:crown"))
        let parameters = SupabaseRewardRepository.parameters(rewardID: reward.id, grantKey: reward.grantKey())
        let data = try JSONEncoder().encode(parameters)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(body.keys) == ["reward", "grant_key"])
        #expect(body["reward"] as? String == "hat:crown")
        #expect(body["grant_key"] as? String == "grant:hat:crown:achievement:first-commitment")
    }

    @Test("The server's answer maps to a result, and anything unknown is a refusal")
    func results() {
        #expect(SupabaseRewardRepository.result(from: "granted") == .granted)
        #expect(SupabaseRewardRepository.result(from: "already") == .alreadyGranted)
        #expect(SupabaseRewardRepository.result(from: "rejected") == .rejected)
        #expect(SupabaseRewardRepository.result(from: "something new") == .rejected)
    }
}
