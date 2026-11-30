import Foundation
import InItCore

/// ⚠️ SAMPLE DATA ⚠️ Shared goals for the seeded sample circles, so a development build shows a
/// circle with something growing in it. The members are the fictional sample members; nothing here
/// stands for a real person, and none of it is created outside development builds.
public extension DevelopmentFixtures {
    private static func sharedGoalID(_ suffix: String) -> CircleGoalID {
        // The suffix is a literal below, so the UUID string is always well formed.
        CircleGoalID(UUID(uuidString: "30000000-0000-4000-8000-0000000000\(suffix)") ?? UUID())
    }

    /// One shared goal per seeded community, created by that community's sample owner.
    static let sampleCircleGoals: [CircleGoal] = [
        CircleGoal(
            id: sharedGoalID("01"), circleID: couchTo5K.id, title: "Move three times a week", category: .fitness,
            createdBy: sampleMemberIDs[0], createdAt: referenceDate.addingTimeInterval(-35 * 86_400)
        ),
        CircleGoal(
            id: sharedGoalID("02"), circleID: studyLockIn.id, title: "Show up for focused work", category: .education,
            createdBy: sampleMemberIDs[1], createdAt: referenceDate.addingTimeInterval(-28 * 86_400)
        ),
        CircleGoal(
            id: sharedGoalID("03"), circleID: languageLearners.id, title: "A little practice every day", category: .education,
            createdBy: sampleMemberIDs[2], createdAt: referenceDate.addingTimeInterval(-18 * 86_400)
        ),
    ]

    /// The sample members' own commitments linked to those shared goals: each goal a sample member
    /// already shows to a circle is linked to that circle's shared goal. Health-fed goals are left out,
    /// as they would be for anyone.
    static func sampleCollectiveBook(now: Date) -> CollectiveBook {
        var book = CollectiveBook()
        sampleCircleGoals.forEach { book.save($0) }
        for goal in sampleGoals where CollectivePolicy.ineligibility(of: goal, for: goal.ownerID) == nil {
            for shared in sampleCircleGoals where goal.sharedWith.contains(shared.circleID) {
                book.add(CommitmentShare(
                    circleID: shared.circleID,
                    circleGoalID: shared.id,
                    goalID: goal.id,
                    ownerID: goal.ownerID,
                    sharedAt: min(now.addingTimeInterval(-14 * 86_400), max(goal.createdAt, shared.createdAt))
                ))
            }
        }
        return book
    }
}
