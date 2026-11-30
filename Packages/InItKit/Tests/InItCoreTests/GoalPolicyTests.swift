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

    @Test("Finance, habit reduction, wellness, recovery and sleep are sensitive")
    func sensitiveSet() {
        let sensitive = Set(GoalCategory.allCases.filter(\.isSensitiveByDefault))
        #expect(sensitive == [.finance, .habitReduction, .wellness, .recovery, .sleep])
    }

    @Test("Handles are validated")
    func handles() {
        #expect(UserProfile.isValidHandle("sam.k_1"))
        #expect(!UserProfile.isValidHandle("ab"))
        #expect(!UserProfile.isValidHandle(".sam"))
        #expect(!UserProfile.isValidHandle("Sam"))
        #expect(!UserProfile.isValidHandle("sam k"))
    }

    @Test("Auth validation rules")
    func authValidation() {
        #expect(throws: AuthError.invalidEmail) { try AuthValidation.validate(email: "nope") }
        #expect(throws: AuthError.weakPassword(minimumLength: 8)) { try AuthValidation.validate(password: "short") }
        #expect(AuthValidation.normalize(email: "  A@B.co ") == "a@b.co")
        // The form's live hint and the check on submit are the same rule.
        #expect(AuthValidation.charactersShort(password: "") == AuthValidation.minimumPasswordLength)
        #expect(AuthValidation.charactersShort(password: "short") == 3)
        #expect(AuthValidation.charactersShort(password: "exactly8") == 0)
        #expect(AuthValidation.charactersShort(password: "comfortably long") == 0)
        #expect(throws: Never.self) { try AuthValidation.validate(password: "exactly8") }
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
