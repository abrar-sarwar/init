import Foundation
import Testing
@testable import InItCore
@testable import InItSupabase

@Suite("Achievement visibility RPC")
struct AchievementVisibilityEncodingTests {
    @Test("The narrowing call sends exactly the names migration 0020 declares")
    func parameters() throws {
        let body = try JSONEncoder().encode(SupabaseAchievementRepository.VisibilityParameters(
            achievement_id: "at-peace",
            visibility: "private"
        ))
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(json == ["achievement_id": "at-peace", "visibility": "private"])
    }
}
