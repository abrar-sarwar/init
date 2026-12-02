import Foundation
@testable import InItCore
import Testing

@Suite("Leaderboards")
struct LeaderboardTests {
    private func snapshot(_ done: Double, of target: Double) -> ProgressSnapshot {
        ProgressSnapshot(
            goalID: GoalID(),
            periodStart: Date(),
            periodEnd: nil,
            accumulatedValue: done,
            targetValue: target,
            currentStreak: nil,
            evidenceBreakdown: [:],
            entryCount: 1
        )
    }

    @Test("Off by default and never available for sensitive circles")
    func gating() {
        var study = Circle(name: "Study", ownerID: UserID(), focusCategories: [.education])
        #expect(!LeaderboardEngine.isActive(for: study))
        study.leaderboardEnabled = true
        #expect(LeaderboardEngine.isActive(for: study))
        for category in GoalCategory.allCases where category.isSensitiveByDefault {
            var circle = Circle(name: "S", ownerID: UserID(), focusCategories: [.education, category])
            circle.leaderboardEnabled = true
            #expect(!LeaderboardEngine.isAllowed(for: circle))
            #expect(!LeaderboardEngine.isActive(for: circle))
        }
    }

    @Test("Ranks by consistency toward each person's own target, ties share a rank, sensitive goals never count")
    func ranking() {
        let a = UserID(), b = UserID(), c = UserID(), d = UserID()
        let entries = LeaderboardEngine.rank([
            .init(userID: a, goals: [(.fitness, snapshot(1, of: 3))]), // 33% of a small target
            .init(userID: b, goals: [(.fitness, snapshot(50, of: 100)), (.reading, snapshot(20, of: 20))]), // 75%
            .init(userID: c, goals: [(.education, snapshot(900, of: 1200)), (.finance, snapshot(0, of: 500))]), // finance ignored → 75%
            .init(userID: d, goals: [(.recovery, snapshot(1, of: 1))]), // nothing countable
        ])
        #expect(entries.count == 3)
        #expect(!entries.contains { $0.userID == d })
        #expect(Set(entries.filter { $0.rank == 1 }.map(\.userID)) == [b, c])
        #expect(entries.last?.userID == a)
        #expect(entries.last?.rank == 3)
        #expect(entries.allSatisfy { (0 ... 1).contains($0.score) })
        #expect(LeaderboardEngine.rank([]).isEmpty)
    }
}
