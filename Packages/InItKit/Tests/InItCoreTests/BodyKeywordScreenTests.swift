import Foundation
import Testing
@testable import InItCore

@Suite("Body-related wording is never ranked")
struct BodyKeywordScreenTests {
    private let start = LocalDay(year: 2026, month: 12, day: 3)

    private func make(_ title: String, unit: String = "days", mode: CommitmentMode) throws -> GroupCommitment {
        try GroupCommitment(
            circleID: CircleID(), creatorID: UserID(), title: title, mode: mode,
            metric: CommitmentMetric(category: .fitness, unitLabel: unit), sharedTarget: 10, startDay: start, endDay: start.adding(days: 13)
        )
    }

    @Test("The screen finds weight, food, body and sleep wording by whole words")
    func detect() {
        #expect(SensitiveMetricTag.detect(in: "Lose weight together").contains(.weightLoss))
        #expect(SensitiveMetricTag.detect(in: "Drop 5 lbs").contains(.weightLoss))
        #expect(SensitiveMetricTag.detect(in: "Cut 10 kg").contains(.weightLoss))
        #expect(SensitiveMetricTag.detect(in: "Under 1800 kcal").contains(.calorieRestriction))
        #expect(SensitiveMetricTag.detect(in: "Count calories").contains(.calorieRestriction))
        #expect(SensitiveMetricTag.detect(in: "16:8 fasting").contains(.fasting))
        #expect(SensitiveMetricTag.detect(in: "Body fat down").contains(.bodyComposition))
        #expect(SensitiveMetricTag.detect(in: "Waist inches").contains(.bodyComposition))
        #expect(SensitiveMetricTag.detect(in: "BMI goal").contains(.bodyComposition))
        #expect(SensitiveMetricTag.detect(in: "Sleep deprivation week").contains(.sleep))
        #expect(SensitiveMetricTag.detect(in: "Eat breakfast, run faster").isEmpty, "whole words only")
        #expect(SensitiveMetricTag.detect(in: "Read 20 pages").isEmpty)
    }

    @Test("A competitive commitment that reads as body-related is refused; other modes carry the tag")
    func commitments() throws {
        for title in ["Lose weight", "Fasting week", "Hit 2000 kcal", "Smaller waist"] {
            #expect(throws: GroupCommitmentError.self) { try make(title, mode: .competitive) }
        }
        #expect(throws: GroupCommitmentError.self) { try make("Steady", unit: "lbs", mode: .competitive) }
        _ = try make("Read together", mode: .competitive)
        let together = try make("Lose weight together", mode: .together)
        #expect(together.metric.tags.contains(.weightLoss), "tagged without the creator choosing")
        #expect(together.metric.sharing == .personalOnly)
        #expect(together.competitiveMetric == nil)
    }

    @Test("Stored commitments are not re-screened by words when decoded")
    func decodeKeepsStored() throws {
        let stored = try make("Read together", mode: .competitive)
        let data = try JSONEncoder().encode(stored)
        let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "Read together", with: "Lose weight")
        #expect(throws: Never.self) { try JSONDecoder().decode(GroupCommitment.self, from: Data(json.utf8)) }
    }

    @Test("A competitive challenge named like a diet is refused and shows no leaderboard")
    func challenges() {
        var challenge = Challenge(
            circleID: nil, creatorID: UserID(), title: "Lose weight fast", startDate: Date(timeIntervalSince1970: 1_796_000_000),
            endDate: Date(timeIntervalSince1970: 1_797_000_000), kind: .competitive, measure: .sessions(unitLabel: "check-ins"), target: 10
        )
        #expect(throws: ChallengeError.sensitiveCompetition) { try ChallengePolicy.validate(challenge, circle: nil) }
        #expect(!ChallengePolicy.showsLeaderboard(challenge, circle: nil))
        challenge.title = "Read more"
        #expect(throws: Never.self) { try ChallengePolicy.validate(challenge, circle: nil) }
        #expect(ChallengePolicy.showsLeaderboard(challenge, circle: nil))
    }
}
