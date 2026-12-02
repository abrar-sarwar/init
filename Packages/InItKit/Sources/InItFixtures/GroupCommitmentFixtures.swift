import Foundation
import InItCore

/// ⚠️ DEVELOPMENT FIXTURES ⚠️ Sample group commitments, members' days and circle activity, so Today,
/// the commitment screen and the feed have someone on them. Fictional people, fictional numbers, a
/// frozen clock (`referenceDate`, Thursday 3 December 2026, 09:00 UTC).
public extension DevelopmentFixtures {
    /// The circle the sample commitments belong to (the sample user owns it).
    static var commitmentCircle: Circle {
        morningRunners
    }

    static let commitmentToday = LocalDay(year: 2026, month: 12, day: 3)

    static let togetherStepsID = GroupCommitmentID(UUID(uuidString: "40000000-0000-4000-8000-000000000001")!)
    static let sideBySideReadingID = GroupCommitmentID(UUID(uuidString: "40000000-0000-4000-8000-000000000002")!)
    static let competitiveStepsID = GroupCommitmentID(UUID(uuidString: "40000000-0000-4000-8000-000000000003")!)
    static let sleepTogetherID = GroupCommitmentID(UUID(uuidString: "40000000-0000-4000-8000-000000000004")!)

    /// Four sample commitments: the three modes, and a personal-only (sleep) one that can only be done together.
    static var sampleGroupCommitments: [GroupCommitment] {
        let circleID = commitmentCircle.id
        let monday = commitmentToday.weekStart
        func make(
            _ id: GroupCommitmentID, _ title: String, _ mode: CommitmentMode, _ metric: CommitmentMetric,
            target: Double = 0, period: TargetPeriod = .overall, daily: Double = 1, start: LocalDay, end: LocalDay
        ) -> GroupCommitment {
            // Fixture values are valid by construction; a failure here is a bug in the fixture.
            // swiftlint:disable:next force_try
            try! GroupCommitment(
                id: id, circleID: circleID, creatorID: currentUserID, title: title, mode: mode, metric: metric,
                sharedTarget: target, targetPeriod: period, dailyTarget: daily, restDaysPerWeek: 1, startDay: start, endDay: end,
                createdAt: referenceDate.addingTimeInterval(-7 * 86_400)
            )
        }
        return [
            make(
                togetherStepsID, "70,000 steps this week", .together,
                CommitmentMetric(source: .healthSteps, category: .fitness, unitLabel: "steps"),
                target: 70_000, period: .weekly, daily: 8000, start: monday, end: monday.adding(days: 6)
            ),
            make(
                sideBySideReadingID, "Read before bed", .sideBySide,
                CommitmentMetric(category: .reading, unitLabel: "days"),
                start: monday.adding(days: -7), end: monday.adding(days: 20)
            ),
            make(
                competitiveStepsID, "Weekend step showdown", .competitive,
                CommitmentMetric(source: .healthSteps, category: .fitness, unitLabel: "steps"),
                daily: 6000, start: monday, end: monday.adding(days: 6)
            ),
            make(
                sleepTogetherID, "Lights out by 11", .together,
                CommitmentMetric(source: .healthSleep, category: .sleep, tags: [.sleep], unitLabel: "nights"),
                target: 20, period: .overall, start: monday.adding(days: -7), end: monday.adding(days: 20)
            ),
        ]
    }

    static let focusInvitationID = GroupCommitmentID(UUID(uuidString: "40000000-0000-4000-8000-000000000005")!)

    /// A together commitment the sample user has been invited to but has not answered. Kept out of
    /// `sampleGroupCommitments` so counts of the joined ones stay what they were.
    static var sampleInvitedCommitment: GroupCommitment {
        let monday = commitmentToday.weekStart
        // swiftlint:disable:next force_try
        return try! GroupCommitment(
            id: focusInvitationID, circleID: commitmentCircle.id, creatorID: sampleMemberIDs[0], title: "Focus hour together",
            mode: .together, metric: CommitmentMetric(source: .focusTimer, category: .personalProjects, unitLabel: "minutes"),
            sharedTarget: 600, targetPeriod: .weekly, dailyTarget: 25, restDaysPerWeek: 1, startDay: monday,
            endDay: monday.adding(days: 27),
            createdAt: referenceDate.addingTimeInterval(-3600)
        )
    }

    private static func participation(
        _ id: GroupCommitmentID, _ user: UserID, sharing: SharingDetail = .completionOnly, consent: Bool = false, hidesName: Bool = false
    ) -> CommitmentParticipation {
        CommitmentParticipation(
            commitmentID: id, userID: user, state: .joined,
            settings: ParticipationSettings(timeZoneID: "UTC", sharing: sharing, competitiveConsent: consent),
            joinedAt: referenceDate.addingTimeInterval(-6 * 86_400), hidesName: hidesName
        )
    }

    static var sampleGroupCommitmentBook: GroupCommitmentBook {
        let members = [currentUserID] + Array(sampleMemberIDs.prefix(3))
        var participations: [CommitmentParticipation] = []
        for (index, user) in members.enumerated() {
            participations.append(participation(togetherStepsID, user, sharing: index.isMultiple(of: 2) ? .amount : .completionOnly))
            participations.append(participation(sideBySideReadingID, user))
            participations.append(participation(sleepTogetherID, user))
        }
        participations.append(participation(competitiveStepsID, currentUserID, sharing: .amount, consent: true))
        participations.append(participation(competitiveStepsID, sampleMemberIDs[0], sharing: .amount, consent: true))
        participations.append(participation(competitiveStepsID, sampleMemberIDs[1]))

        var contributions: [String: CommitmentContribution] = [:]
        func add(_ id: GroupCommitmentID, _ user: UserID, day: LocalDay, value: Double, completed: Bool = false) {
            let c = CommitmentContribution(
                commitmentID: id, userID: user, day: day, value: value, completed: completed,
                recordedAt: MemberCalendar.startOfDay(day, timeZoneID: "UTC").addingTimeInterval(20 * 3600)
            )
            contributions[c.idempotencyKey] = c
        }
        let monday = commitmentToday.weekStart
        for offset in 0 ..< 3 {
            let day = monday.adding(days: offset)
            for (index, user) in members.enumerated() {
                add(togetherStepsID, user, day: day, value: Double(6000 + index * 1500 + offset * 400))
                add(sleepTogetherID, user, day: day, value: 0, completed: (index + offset) % 3 != 2)
            }
            add(competitiveStepsID, currentUserID, day: day, value: 7200)
            add(competitiveStepsID, sampleMemberIDs[0], day: day, value: 9100)
        }
        for offset in 1 ... 6 {
            let day = commitmentToday.adding(days: -offset)
            for user in members.prefix(3) where offset != 3 || user != currentUserID {
                add(sideBySideReadingID, user, day: day, value: 0, completed: true)
            }
        }
        // One invitation waiting for the sample user, started by another member of the circle.
        participations.append(participation(focusInvitationID, sampleMemberIDs[0]))
        participations.append(CommitmentParticipation(
            commitmentID: focusInvitationID, userID: currentUserID, state: .invited,
            settings: ParticipationSettings(timeZoneID: "UTC"), joinedAt: referenceDate.addingTimeInterval(-3600)
        ))
        return GroupCommitmentBook(
            commitments: sampleGroupCommitments + [sampleInvitedCommitment], participations: participations, contributions: contributions
        )
    }

    /// A few feed entries, oldest to newest, with a reaction or two.
    static var sampleCircleActivityBook: CircleActivityBook {
        let circleID = commitmentCircle.id
        let commitments = sampleGroupCommitments
        let events: [CircleActivityEvent] = [
            .challengeStarted(commitments[0], circleID: circleID, at: referenceDate.addingTimeInterval(-3 * 86_400)),
            .memberJoined(circleID: circleID, member: sampleMemberIDs[2], at: referenceDate.addingTimeInterval(-2 * 86_400)),
            .memberCompleted(
                commitments[1], circleID: circleID, member: sampleMemberIDs[0], day: commitmentToday.adding(days: -1),
                at: referenceDate.addingTimeInterval(-20 * 3600)
            ),
            .milestone(
                commitments[0],
                circleID: circleID,
                percent: 50,
                periodStart: commitmentToday.weekStart,
                at: referenceDate.addingTimeInterval(-5 * 3600)
            ),
            .achievementUnlocked(
                circleID: circleID, member: sampleMemberIDs[1], achievementID: "first-week", title: "First full week",
                at: referenceDate.addingTimeInterval(-2 * 3600)
            ),
        ]
        let reactions = [
            EventReaction(
                eventID: events[2].id,
                userID: currentUserID,
                kind: .clap,
                createdAt: referenceDate.addingTimeInterval(-19 * 3600)
            ),
            EventReaction(
                eventID: events[3].id,
                userID: sampleMemberIDs[0],
                kind: .cheer,
                createdAt: referenceDate.addingTimeInterval(-4 * 3600)
            ),
        ]
        return CircleActivityBook(events: events, reactions: reactions, readMarks: [
            CircleActivityBook.key(circleID, currentUserID): referenceDate.addingTimeInterval(-6 * 3600),
        ])
    }

    /// Environment for previews and tests: the sample circle's members, no blocks, the frozen clock.
    static var commitmentEnvironment: CommitmentEnvironment {
        let owner = currentUserID
        let circleID = commitmentCircle.id
        let members = Set([currentUserID] + sampleMemberIDs)
        let names = Dictionary(uniqueKeysWithValues: ([currentProfile] + sampleProfiles).map { ($0.id, $0.displayName) })
        return CommitmentEnvironment(
            role: { user, circle in circle == circleID && members.contains(user) ? (user == owner ? .owner : .member) : nil },
            hidden: { _ in [] },
            name: { names[$0] },
            areFriends: { _, _ in false },
            now: { referenceDate },
            circleMembers: { circle in circle == circleID ? Array(members) : [] }
        )
    }

    static var activityEnvironment: ActivityEnvironment {
        let circleID = commitmentCircle.id
        let members = Set([currentUserID] + sampleMemberIDs)
        let names = Dictionary(uniqueKeysWithValues: ([currentProfile] + sampleProfiles).map { ($0.id, $0.displayName) })
        return ActivityEnvironment(
            isMember: { user, circle in circle == circleID && members.contains(user) },
            circles: { members.contains($0) ? [circleID] : [] },
            hidden: { _ in [] },
            name: { names[$0] },
            now: { referenceDate }
        )
    }
}
