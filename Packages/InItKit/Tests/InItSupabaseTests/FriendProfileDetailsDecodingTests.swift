import Foundation
import InItCore
import Testing
@testable import InItSupabase

@Suite("friend_profile_details decoding")
struct FriendProfileDetailsDecodingTests {
    @Test("null (not a friend, or blocked) is nil, not an error")
    func null() throws {
        #expect(try SupabaseFriendProfileDetailsRepository.decode(Data("null".utf8)) == nil)
    }

    @Test("The server's date format and shape decode")
    func shape() throws {
        let json = #"""
        {"sharedCircleCount":0,"sharedCircles":[],"sharedChallengeCount":0,"sharedChallenges":[],"mutualFriendCount":1,
         "mutualFriends":[{"id":"00000000-0000-4000-8000-0000000000f1","handle":"ann","displayName":"Ann","avatarURL":null}],
         "achievements":[{"achievementID":"day-one","visibility":"friends","unlockedAt":"2026-12-03T09:00:00Z"}],"sharedGoals":[]}
        """#
        let details = try #require(try SupabaseFriendProfileDetailsRepository.decode(Data(json.utf8)))
        #expect(details.mutualFriends.map(\.handle) == ["ann"])
        #expect(details.achievements.first?.unlockedAt == Date(timeIntervalSince1970: 1_796_288_400))
    }
}
