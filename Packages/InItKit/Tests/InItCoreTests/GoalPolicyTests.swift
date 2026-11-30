import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("Goal policies")
struct GoalPolicyTests {
    @Test("Sensitive categories default to private visibility", arguments: GoalCategory.allCases)
    func defaultVisibility(category: GoalCategory) {
        let goal = Goal(ownerID: UserID(), title: "x", category: category, target: .completion())
        #expect(goal.visibility == .private)
        if category.isSensitiveByDefault {
            #expect(GoalVisibility.default(for: category) == .private)
        }
    }

    @Test("Finance, habit reduction and wellness are sensitive")
    func sensitiveSet() {
        let sensitive = Set(GoalCategory.allCases.filter(\.isSensitiveByDefault))
        #expect(sensitive == [.finance, .habitReduction, .wellness])
    }

    @Test("Explicit visibility is respected")
    func explicitVisibility() {
        let goal = Goal(ownerID: UserID(), title: "x", category: .fitness, target: .completion(), visibility: .public)
        #expect(goal.visibility == .public)
    }

    @Test("Manual entries are self-reported; device sources are device-corroborated")
    func evidenceDefaults() {
        #expect(ProgressSource.manual.defaultEvidence == .selfReported)
        #expect(ProgressSource.healthKit.defaultEvidence == .deviceCorroborated)
        #expect(ProgressSource.integration(name: "strava").defaultEvidence == .inferred)
        #expect(EvidenceClassification.unconfirmed < .selfReported)
        #expect(EvidenceClassification.selfReported < .deviceCorroborated)
    }

    @Test("Goal round-trips through Codable")
    func codable() throws {
        let original = DevelopmentFixtures.savingsGoal
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Goal.self, from: data)
        #expect(decoded == original)
    }

    @Test("Typed identifiers are distinct types with stable encoding")
    func identifiers() throws {
        let raw = UUID()
        let goalID = GoalID(raw)
        let data = try JSONEncoder().encode(goalID)
        #expect(String(decoding: data, as: UTF8.self) == "\"\(raw.uuidString)\"")
        #expect(try JSONDecoder().decode(GoalID.self, from: data) == goalID)
    }
}
