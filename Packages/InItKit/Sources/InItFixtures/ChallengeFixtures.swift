import Foundation
import InItCore

/// ⚠️ DEVELOPMENT FIXTURES ⚠️ Sample challenges and the sample members taking part in them, so
/// boards have someone on them. Fictional people, fictional progress.
public extension DevelopmentFixtures {
    private static func challengeID(_ suffix: Int) -> ChallengeID {
        ChallengeID(UUID(uuidString: "30000000-0000-4000-8000-00000000000\(suffix)")!)
    }

    /// Extra sample goals that make duration challenges meaningful.
    static let challengeSampleGoals: [Goal] = [
        Goal(
            id: GoalID(UUID(uuidString: "10000000-0000-4000-8000-000000000015")!),
            ownerID: sampleMemberIDs[1],
            title: "Deep work, 50 minutes",
            category: .programming,
            target: GoalTarget(metric: .duration, value: 50 * 60, cadence: .daily),
            visibility: .circles,
            createdAt: referenceDate.addingTimeInterval(-25 * 86_400),
            sharedWith: [studyLockIn.id]
        ),
        Goal(
            id: GoalID(UUID(uuidString: "10000000-0000-4000-8000-000000000016")!),
            ownerID: sampleMemberIDs[0],
            title: "Read 30 minutes",
            category: .reading,
            target: GoalTarget(metric: .duration, value: 30 * 60, cadence: .daily),
            visibility: .circles,
            createdAt: referenceDate.addingTimeInterval(-25 * 86_400),
            sharedWith: [studyLockIn.id]
        ),
    ]

    static func challengeSampleEntries(now: Date) -> [ProgressEntry] {
        let today = Calendar.current.startOfDay(for: now)
        func at(_ daysAgo: Int, _ hour: Double) -> Date {
            min(today.addingTimeInterval(Double(-daysAgo) * 86_400 + hour * 3600), now.addingTimeInterval(-60))
        }
        var entries: [ProgressEntry] = []
        for day in 0 ..< 12 {
            // Deterministic ids so reseeding never duplicates; a day off here and there is normal.
            if day % 4 != 3 {
                entries.append(ProgressEntry(
                    id: ProgressEntryID(StableID.uuid("fixture-deepwork-\(day)")), goalID: challengeSampleGoals[0].id,
                    value: 50 * 60, recordedAt: at(day, 10), source: .timer, note: "Focus session"
                ))
            }
            if day % 3 != 2 {
                entries.append(ProgressEntry(
                    id: ProgressEntryID(StableID.uuid("fixture-reading-\(day)")), goalID: challengeSampleGoals[1].id,
                    value: 30 * 60, recordedAt: at(day, 21)
                ))
            }
            if day >= 2, day % 5 != 4 {
                entries.append(ProgressEntry(
                    id: ProgressEntryID(StableID.uuid("fixture-korean-\(day)")), goalID: sampleGoals[2].id,
                    value: 25 * 60, recordedAt: at(day, 19)
                ))
            }
        }
        return entries
    }

    static func sampleChallenges(now: Date) -> [Challenge] {
        let today = Calendar.current.startOfDay(for: now)
        func day(_ offset: Int) -> Date {
            today.addingTimeInterval(Double(offset) * 86_400)
        }
        return [
            Challenge(
                id: challengeID(1), circleID: studyLockIn.id, creatorID: sampleMemberIDs[1],
                title: "100 hours of focus",
                detail: "Every focused minute from everyone adds to one shared total. Study, code, read: it all counts.",
                emoji: "📚", startDate: day(-10), endDate: day(20), kind: .collective, measure: .duration, target: 100 * 3600,
                categories: [.education, .programming, .reading, .career], visibility: .public, leaderboardEnabled: true,
                createdAt: day(-12)
            ),
            Challenge(
                id: challengeID(2), circleID: studyLockIn.id, creatorID: sampleMemberIDs[1],
                title: "Two-week consistency sprint",
                detail: "Bring your own goal. You're ranked on how fully you keep your own commitment, not on who does the most.",
                emoji: "⚡️", startDate: day(-6), endDate: day(8), kind: .competitive, measure: .commitment,
                visibility: .public, leaderboardEnabled: true, restDaysPerWeek: 1, createdAt: day(-8)
            ),
            Challenge(
                id: challengeID(3), circleID: languageLearners.id, creatorID: sampleMemberIDs[2],
                title: "30-day lock-in", detail: "Different goals, same thirty days. Pick what you're locking in on and keep showing up.",
                emoji: "🔒", startDate: day(-4), endDate: day(26), kind: .parallel, measure: .commitment,
                visibility: .public, restDaysPerWeek: 1, createdAt: day(-6)
            ),
            Challenge(
                id: challengeID(4), circleID: nil, creatorID: sampleMemberIDs[1],
                title: "Fifty coding sessions", detail: "A community-wide push: fifty logged coding sessions between all of us.",
                emoji: "💻", startDate: day(-5), endDate: day(16), kind: .collective, measure: .sessions(unitLabel: "sessions"), target: 50,
                categories: [.programming, .technology], visibility: .public, createdAt: day(-6)
            ),
        ]
    }

    static func sampleChallengeParticipants(now: Date) -> [ChallengeParticipant] {
        let challenges = sampleChallenges(now: now)
        func joined(_ challenge: Challenge) -> Date {
            challenge.startDate.addingTimeInterval(3600)
        }
        let deepWork = ChallengeCommitment(goal: challengeSampleGoals[0])
        let reading = ChallengeCommitment(goal: challengeSampleGoals[1])
        let korean = ChallengeCommitment(goal: sampleGoals[2])
        return [
            ChallengeParticipant(
                challengeID: challenges[0].id,
                userID: sampleMemberIDs[1],
                joinedAt: joined(challenges[0]),
                commitments: [deepWork]
            ),
            ChallengeParticipant(
                challengeID: challenges[0].id,
                userID: sampleMemberIDs[0],
                joinedAt: joined(challenges[0]),
                commitments: [reading]
            ),
            ChallengeParticipant(
                challengeID: challenges[0].id,
                userID: sampleMemberIDs[2],
                joinedAt: joined(challenges[0]),
                commitments: [korean]
            ),
            ChallengeParticipant(
                challengeID: challenges[1].id,
                userID: sampleMemberIDs[1],
                joinedAt: joined(challenges[1]),
                commitments: [deepWork]
            ),
            ChallengeParticipant(
                challengeID: challenges[1].id,
                userID: sampleMemberIDs[0],
                joinedAt: joined(challenges[1]),
                commitments: [reading]
            ),
            ChallengeParticipant(
                challengeID: challenges[1].id,
                userID: sampleMemberIDs[2],
                joinedAt: joined(challenges[1]),
                commitments: [korean]
            ),
            ChallengeParticipant(
                challengeID: challenges[2].id,
                userID: sampleMemberIDs[2],
                joinedAt: joined(challenges[2]),
                commitments: [korean]
            ),
            ChallengeParticipant(
                challengeID: challenges[3].id,
                userID: sampleMemberIDs[1],
                joinedAt: joined(challenges[3]),
                commitments: [deepWork]
            ),
        ]
    }

    static func sampleChallengeBook(now: Date) -> ChallengeBook {
        ChallengeBook(challenges: sampleChallenges(now: now), participants: sampleChallengeParticipants(now: now))
    }

    /// Circle access for previews and tests without a circle store: owners own, sample members are members.
    static let fixtureChallengeAccess: ChallengeLedger.AccessProvider = { userID, circleID in
        let circle = (memberCircles + discoverableCircles).first { $0.id == circleID }
        let seeded = sampleMemberships.first { $0.0 == circleID && $0.1 == userID }?.2
        let member = userID == currentUserID && memberCircles.contains { $0.id == circleID } ? CircleMembershipRole.member : nil
        return ChallengeLedger.CircleAccess(circle: circle, role: circle?.ownerID == userID ? .owner : (seeded ?? member))
    }
}
