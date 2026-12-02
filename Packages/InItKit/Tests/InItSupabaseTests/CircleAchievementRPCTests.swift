import Foundation
import Testing
@testable import InItCore
@testable import InItSupabase

@Suite("Circle achievements: how the server's answer is read and what is sent")
struct CircleAchievementRPCTests {
    private let circle = CircleID(UUID(uuidString: "20000000-0000-4000-8000-0000000000c1")!)

    private func overview(_ json: String) throws -> SupabaseCircleAchievementRepository.Overview {
        try SupabaseRPC.decoder().decode(SupabaseCircleAchievementRepository.Overview.self, from: Data(json.utf8))
    }

    @Test("The overview document becomes a state: unlocks with counts only, progress for every definition, owned decorations")
    func decodes() throws {
        let parsed = try overview("""
        {"circle_id":"20000000-0000-4000-8000-0000000000c1",
         "unlocks":[{"achievement_id":"circle-steady-week","unlocked_at":"2026-12-02T10:00:00.5+00:00","version":1,
                     "evidence":{"members":3,"days":7,"version":1},"commitment_id":null},
                    {"achievement_id":"circle-from-the-future","unlocked_at":"2026-12-02T10:00:00+00:00","version":4,
                     "evidence":{"members":2,"days":1,"version":4},"commitment_id":null}],
         "progress":[{"achievement_id":"circle-days-100","progress":41},{"achievement_id":"circle-days-25","progress":99999}],
         "rewards":["decoration:fireflies"]}
        """)
        let state = SupabaseCircleAchievementRepository.state(from: parsed, fetchedAt: Date(timeIntervalSince1970: 0))
        #expect(state.circleID == circle)
        #expect(state.unlocks.map(\.achievementID) == [.circleSteadyWeek], "an id this build does not know is skipped")
        #expect(state.unlock(.circleSteadyWeek)?.evidence == CircleAchievementEvidence(memberCount: 3, daySpan: 7, version: 1))
        #expect(state.progress.count == CircleAchievementCatalog.definitions.count)
        #expect(state.progress(for: .circleDays100)?.progress == 41)
        #expect(state.progress(for: .circleDays25)?.progress == 25, "capped at the target")
        #expect(state.ownedRewardIDs == ["decoration:fireflies"])
    }

    @Test("Every RPC sends every parameter it declares, null when empty")
    func parameters() {
        #expect(Set(SupabaseCircleAchievementRepository.overviewParameters(circleID: nil).keys) == ["for_circle"])
        #expect(SupabaseCircleAchievementRepository.overviewParameters(circleID: nil)["for_circle"] == RPCValue.null)
        #expect(Set(SupabaseCircleAchievementRepository.evaluateParameters(circleID: circle).keys) == ["circle"])
        let none = SupabaseCircleAchievementRepository.decorationParameters(nil, circleID: circle)
        #expect(Set(none.keys) == ["circle", "reward"] && none["reward"] == RPCValue.null)
        let some = SupabaseCircleAchievementRepository.decorationParameters("decoration:fireflies", circleID: circle)
        #expect(some["reward"] == RPCValue.string("decoration:fireflies"))
    }

    @Test("There is no call that writes an unlock: the repository exposes only reads, an evaluation and a decoration")
    func noWritePath() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        let source = try String(
            contentsOf: url.appending(path: "Packages/InItKit/Sources/InItSupabase/SupabaseCircleAchievementRepository.swift"),
            encoding: .utf8
        )
        for forbidden in [".insert(", ".update(", ".upsert(", ".delete(", "submit_achievement_unlock"] {
            #expect(!source.contains(forbidden), "\(forbidden)")
        }
        #expect(source.contains("evaluate_circle_achievements") && source.contains("circle_achievement_overview"))
    }
}
