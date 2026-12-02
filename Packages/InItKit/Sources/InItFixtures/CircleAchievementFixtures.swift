import Foundation
import InItCore

/// ⚠️ DEVELOPMENT FIXTURES ⚠️ A sample circle achievement state for previews and the development build: the sample circle has
/// earned its first rung and is partway up the next. Fictional counts, frozen clock (`referenceDate`).
public extension DevelopmentFixtures {
    static func sampleCircleAchievementState(circleID: CircleID = commitmentCircle.id) -> CircleAchievementState {
        let earned = referenceDate.addingTimeInterval(-9 * 86_400)
        let unlocks = [
            CircleAchievementUnlock(
                circleID: circleID, achievementID: .circleFirstCommitment, unlockedAt: earned, version: 1,
                evidence: CircleAchievementEvidence(memberCount: 3, daySpan: 7, version: 1), commitmentID: sideBySideReadingID
            ),
            CircleAchievementUnlock(
                circleID: circleID, achievementID: .circleDays25, unlockedAt: earned.addingTimeInterval(4 * 86_400), version: 1,
                evidence: CircleAchievementEvidence(memberCount: 3, daySpan: 11, version: 1)
            ),
        ]
        let partial: [AchievementID: Int] = [.circleSteadyWeek: 5, .circleDays100: 41]
        let progress = CircleAchievementCatalog.definitions.map { definition in
            CircleAchievementProgress(
                achievementID: definition.id,
                progress: unlocks.contains { $0.achievementID == definition.id } ? definition.target : (partial[definition.id] ?? 0),
                target: definition.target
            )
        }
        return CircleAchievementState(circleID: circleID, unlocks: unlocks, progress: progress, fetchedAt: referenceDate)
    }
}
