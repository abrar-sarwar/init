import Foundation
import Testing
@testable import InItCore
@testable import InItSupabase

@Suite("Achievement sync encoding")
struct AchievementSyncTests {
    private let now = Date(timeIntervalSince1970: 1_796_288_400)

    private func keys(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("An unlock is sent as id, key, time, visibility and version, and nothing else")
    func unlockParameters() throws {
        let unlock = AchievementUnlock(achievementID: .centuryClub, unlockedAt: now, definitionVersion: 2, visibility: .friends)
        let body = try keys(SupabaseAchievementRepository.parameters(for: unlock))
        #expect(Set(body.keys) == ["achievement", "key", "unlocked", "unlock_visibility", "version"])
        #expect(body["key"] as? String == "unlock:century-club")
        #expect(body["unlock_visibility"] as? String == "friends")
        #expect(body["version"] as? Int == 2)
    }

    @Test("Only social facts are sent to the server; health events cannot be encoded as rows")
    func onlySocialRows() {
        let day = DayKey(now, calendar: Calendar(identifier: .gregorian))
        let events: [AchievementEvent] = [
            .healthDayTotal(.steps, dayKey: day, value: 9000, at: now),
            .healthDayTotal(.mindfulMinutes, dayKey: day, value: 40, at: now),
            .workoutCompleted(dayKey: day, verified: true, at: now),
            .focusSessionCompleted(sessionID: "s", minutes: 25, at: now, dayKey: day),
            .circleCreated(circleID: CircleID(), at: now),
            .challengeCompleted(challengeID: "c", collective: true, at: now),
        ]
        let rows = SupabaseAchievementRepository.rows(from: events)
        #expect(rows.map(\.kind) == ["circle_created", "challenge_completed"])
        #expect(rows.allSatisfy { $0.key.hasPrefix("circle-created:") || $0.key.hasPrefix("challenge-completed:") })
    }
}
