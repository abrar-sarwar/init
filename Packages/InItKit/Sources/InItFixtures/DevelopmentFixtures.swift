import Foundation
import InItCore

/// ⚠️ DEVELOPMENT FIXTURES ⚠️
///
/// Deterministic sample data for previews, tests and offline development. Every identifier is
/// fixed so snapshots and tests are stable. Nothing here represents a real person.
/// These fixtures must never be used to seed a production database.
public enum DevelopmentFixtures {
    // MARK: Anchors

    /// A fixed "now" so previews and tests do not drift with the wall clock: 2026-11-29 09:00 UTC.
    public static let referenceDate = Date(timeIntervalSince1970: 1_796_288_400)

    public static let currentUserID = UserID(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
    static let friendUserID = UserID(UUID(uuidString: "00000000-0000-4000-8000-000000000002")!)
    public static let sampleMemberIDs: [UserID] = (2 ... 5).map { UserID(UUID(uuidString: "00000000-0000-4000-8000-00000000000\($0)")!) }

    /// Looks for the sample people, so a starter community's pod shows several different Milos.
    /// Free pieces only.
    static let sampleLooks: [MiloAppearance] = [
        MiloAppearance(colorID: "peach", accessoryID: "headphones", headLeafID: "firstLeaf"),
        MiloAppearance(colorID: "sky", accessoryID: "glasses", headLeafID: "firstLeaf"),
        MiloAppearance(colorID: "lilac", hatID: "beanie", headLeafID: "firstLeaf"),
        MiloAppearance(colorID: "butter", accessoryID: "bow", headLeafID: "firstLeaf"),
    ]

    /// Sample people who populate starter communities. Clearly fictional.
    public static let sampleProfiles: [UserProfile] = withLooks([
        UserProfile(
            id: sampleMemberIDs[0],
            handle: "maya.runs",
            displayName: "Maya (sample)",
            bio: "Slow miles, big smiles.",
            interests: [.fitness, .reading],
            onboardingCompletedAt: referenceDate
        ),
        UserProfile(
            id: sampleMemberIDs[1],
            handle: "theo.codes",
            displayName: "Theo (sample)",
            bio: "Shipping one small thing a day.",
            interests: [.programming, .music],
            onboardingCompletedAt: referenceDate
        ),
        UserProfile(
            id: sampleMemberIDs[2],
            handle: "lin.learns",
            displayName: "Lin (sample)",
            bio: "Spanish, then Korean.",
            interests: [.education, .creative],
            onboardingCompletedAt: referenceDate
        ),
        UserProfile(
            id: sampleMemberIDs[3],
            handle: "ava.saves",
            displayName: "Ava (sample)",
            bio: "Debt-free by 30.",
            interests: [.finance, .wellness],
            onboardingCompletedAt: referenceDate
        ),
    ])

    private static func withLooks(_ profiles: [UserProfile]) -> [UserProfile] {
        profiles.enumerated().map { index, profile in
            var copy = profile
            copy.miloAppearance = sampleLooks[index % sampleLooks.count]
            return copy
        }
    }

    // MARK: Profile

    public static let currentProfile = UserProfile(
        id: currentUserID,
        handle: "sample.user",
        displayName: "Sample User",
        bio: "Fixture profile. Learning Spanish, running slower, saving faster.",
        themeID: nil,
        joinedAt: referenceDate.addingTimeInterval(-90 * 86_400)
    )

    // MARK: Goals

    public static let runGoal = Goal(
        id: GoalID(UUID(uuidString: "10000000-0000-4000-8000-000000000001")!),
        ownerID: currentUserID,
        title: "Run 3 times a week",
        detail: "Easy pace. Consistency over speed.",
        category: .fitness,
        target: GoalTarget(metric: .count(unitLabel: "runs"), value: 3, cadence: .weekly),
        visibility: .circles,
        tracking: .automaticWhenAuthorized,
        createdAt: referenceDate.addingTimeInterval(-60 * 86_400)
    )

    public static let spanishGoal = Goal(
        id: GoalID(UUID(uuidString: "10000000-0000-4000-8000-000000000002")!),
        ownerID: currentUserID,
        title: "20 minutes of Spanish",
        detail: "Any mix of lessons, podcasts or conversation.",
        category: .education,
        target: GoalTarget(metric: .duration, value: 20 * 60, cadence: .daily),
        visibility: .private,
        createdAt: referenceDate.addingTimeInterval(-30 * 86_400)
    )

    public static let savingsGoal = Goal(
        id: GoalID(UUID(uuidString: "10000000-0000-4000-8000-000000000003")!),
        ownerID: currentUserID,
        title: "Save $1,200 emergency fund",
        category: .finance,
        target: GoalTarget(
            metric: .quantity(unitLabel: "dollars"),
            value: 1200,
            cadence: .total(deadline: referenceDate.addingTimeInterval(120 * 86_400))
        ),
        // visibility intentionally omitted: finance is sensitive and must default to private.
        createdAt: referenceDate.addingTimeInterval(-45 * 86_400)
    )

    public static let readingGoal = Goal(
        id: GoalID(UUID(uuidString: "10000000-0000-4000-8000-000000000004")!),
        ownerID: currentUserID,
        title: "Read before bed",
        category: .hobby,
        target: .completion(cadence: .daily),
        createdAt: referenceDate.addingTimeInterval(-10 * 86_400)
    )

    public static let goals: [Goal] = [runGoal, spanishGoal, savingsGoal, readingGoal]

    // MARK: Progress entries

    public static let entries: [ProgressEntry] = {
        func daysAgo(_ days: Double, hour: Double = 7) -> Date {
            referenceDate.addingTimeInterval(-days * 86_400 + (hour - 9) * 3600)
        }
        var entries: [ProgressEntry] = []

        // Two runs this week, one device-corroborated, one self-reported.
        entries.append(ProgressEntry(goalID: runGoal.id, value: 1, recordedAt: daysAgo(1), source: .healthKit))
        entries.append(ProgressEntry(
            goalID: runGoal.id,
            value: 1,
            recordedAt: daysAgo(3),
            source: .manual,
            note: "Treadmill, forgot my watch"
        ))

        // Spanish: streak of 4 days including today.
        for day in 0 ..< 4 {
            entries.append(ProgressEntry(
                goalID: spanishGoal.id,
                value: 22 * 60,
                recordedAt: daysAgo(Double(day), hour: 8),
                source: .manual
            ))
        }

        // Savings: 3 deposits.
        entries.append(ProgressEntry(goalID: savingsGoal.id, value: 300, recordedAt: daysAgo(40)))
        entries.append(ProgressEntry(goalID: savingsGoal.id, value: 250, recordedAt: daysAgo(20)))
        entries.append(ProgressEntry(goalID: savingsGoal.id, value: 200, recordedAt: daysAgo(5)))

        // Reading: streak broken two days ago.
        entries.append(ProgressEntry(goalID: readingGoal.id, value: 1, recordedAt: daysAgo(3, hour: 22)))
        entries.append(ProgressEntry(goalID: readingGoal.id, value: 1, recordedAt: daysAgo(4, hour: 22)))
        return entries
    }()

    // MARK: Circles

    public static let morningRunners = Circle(
        id: CircleID(UUID(uuidString: "20000000-0000-4000-8000-000000000001")!),
        name: "Morning Runners",
        tagline: "Slow miles, good company.",
        visibility: .private,
        ownerID: friendUserID,
        memberCount: 6,
        focusCategories: [.fitness],
        messageOfTheDay: "Sunday long run moved to 8am ☀️",
        createdAt: referenceDate.addingTimeInterval(-50 * 86_400)
    )

    public static let languageLearners = Circle(
        id: CircleID(UUID(uuidString: "20000000-0000-4000-8000-000000000002")!),
        name: "Language Learners",
        tagline: "Every language, every level.",
        visibility: .public,
        ownerID: friendUserID,
        memberCount: 412,
        focusCategories: [.education],
        createdAt: referenceDate.addingTimeInterval(-200 * 86_400)
    )

    public static let debtFree = Circle(
        id: CircleID(UUID(uuidString: "20000000-0000-4000-8000-000000000003")!),
        name: "Debt-Free by 30",
        tagline: "Budgets, wins, and no judgement.",
        visibility: .requestOnly,
        ownerID: friendUserID,
        memberCount: 88,
        focusCategories: [.finance],
        createdAt: referenceDate.addingTimeInterval(-120 * 86_400)
    )

    public static let sketchDaily = Circle(
        id: CircleID(UUID(uuidString: "20000000-0000-4000-8000-000000000004")!),
        name: "Sketch Daily",
        tagline: "One drawing a day. Any skill level.",
        visibility: .public,
        ownerID: friendUserID,
        memberCount: 1204,
        focusCategories: [.creative, .hobby],
        createdAt: referenceDate.addingTimeInterval(-300 * 86_400)
    )

    public static let studyLockIn = Circle(
        id: CircleID(UUID(uuidString: "20000000-0000-4000-8000-000000000005")!),
        name: "Study Lock-In",
        tagline: "Deep work sessions, together.",
        about: "Daily focus blocks for students and self-learners. Post what you're working on, then go do it.",
        visibility: .public, ownerID: friendUserID, memberCount: 268, focusCategories: [.education, .programming, .career],
        messageOfTheDay: "Two 50-minute blocks today. Phones in the other room.", themeID: "ocean", emoji: "📚", inviteCode: "STUDY1",
        isOfficial: true,
        leaderboardEnabled: true,
        createdAt: referenceDate.addingTimeInterval(-90 * 86_400)
    )

    public static let couchTo5K = Circle(
        id: CircleID(UUID(uuidString: "20000000-0000-4000-8000-000000000006")!),
        name: "Couch to 5K",
        tagline: "Beginners welcome. Walk breaks encouraged.",
        visibility: .public, ownerID: friendUserID, memberCount: 731, focusCategories: [.fitness], themeID: "sunset", emoji: "🏃",
        inviteCode: "RUN5K1", isOfficial: true,
        leaderboardEnabled: true,
        createdAt: referenceDate.addingTimeInterval(-150 * 86_400)
    )

    public static let guitarClub = Circle(
        id: CircleID(UUID(uuidString: "20000000-0000-4000-8000-000000000007")!),
        name: "20-Minute Guitar Club",
        tagline: "Twenty minutes a day, every day.",
        visibility: .requestOnly, ownerID: friendUserID, memberCount: 143, focusCategories: [.music, .creative], themeID: "lavender",
        emoji: "🎸", inviteCode: "STRUM1",
        createdAt: referenceDate.addingTimeInterval(-60 * 86_400)
    )

    /// Circles the sample user belongs to.
    public static let memberCircles: [Circle] = [morningRunners, languageLearners]
    /// Circles surfaced in Explore (seeded into the local store on first launch).
    public static let discoverableCircles: [Circle] = [languageLearners, debtFree, sketchDaily, studyLockIn, couchTo5K, guitarClub]

    /// Sample memberships and shared goals that make seeded communities feel alive. Fictional.
    public static let sampleMemberships: [(CircleID, UserID, CircleMembershipRole)] = [
        (couchTo5K.id, sampleMemberIDs[0], .owner), (studyLockIn.id, sampleMemberIDs[1], .owner), (
            languageLearners.id,
            sampleMemberIDs[2],
            .owner
        ),
        (debtFree.id, sampleMemberIDs[3], .owner), (sketchDaily.id, sampleMemberIDs[2], .member), (
            guitarClub.id,
            sampleMemberIDs[1],
            .owner
        ),
        (studyLockIn.id, sampleMemberIDs[2], .member), (couchTo5K.id, sampleMemberIDs[1], .member),
    ]

    public static let sampleGoals: [Goal] = [
        Goal(
            id: GoalID(UUID(uuidString: "10000000-0000-4000-8000-000000000011")!),
            ownerID: sampleMemberIDs[0],
            title: "Run 3 times a week",
            category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "runs"), value: 3, cadence: .weekly),
            visibility: .circles,
            createdAt: referenceDate.addingTimeInterval(-40 * 86_400),
            sharedWith: [couchTo5K.id]
        ),
        Goal(
            id: GoalID(UUID(uuidString: "10000000-0000-4000-8000-000000000012")!),
            ownerID: sampleMemberIDs[1],
            title: "Two focus blocks a day",
            category: .education,
            target: GoalTarget(metric: .count(unitLabel: "blocks"), value: 2, cadence: .daily),
            visibility: .circles,
            createdAt: referenceDate.addingTimeInterval(-30 * 86_400),
            sharedWith: [studyLockIn.id]
        ),
        Goal(
            id: GoalID(UUID(uuidString: "10000000-0000-4000-8000-000000000013")!),
            ownerID: sampleMemberIDs[2],
            title: "25 minutes of Korean",
            category: .education,
            target: GoalTarget(metric: .duration, value: 25 * 60, cadence: .daily),
            visibility: .circles,
            createdAt: referenceDate.addingTimeInterval(-20 * 86_400),
            sharedWith: [languageLearners.id, studyLockIn.id]
        ),
        Goal(
            id: GoalID(UUID(uuidString: "10000000-0000-4000-8000-000000000014")!),
            ownerID: sampleMemberIDs[1],
            title: "Easy 2 km jog",
            category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "jogs"), value: 2, cadence: .weekly),
            visibility: .circles,
            createdAt: referenceDate.addingTimeInterval(-10 * 86_400),
            sharedWith: [couchTo5K.id]
        ),
    ]

    /// Entries for sample goals relative to *now* so communities look active on any day.
    public static func sampleEntries(now: Date) -> [ProgressEntry] {
        func ago(
            _ days: Double,
            _ hour: Double = 8
        ) -> Date {
            Calendar.current.startOfDay(for: now).addingTimeInterval(-days * 86_400 + hour * 3600)
        }
        return [
            ProgressEntry(goalID: sampleGoals[0].id, value: 1, recordedAt: ago(0, 7), source: .healthKit),
            ProgressEntry(goalID: sampleGoals[0].id, value: 1, recordedAt: ago(2, 7), source: .healthKit),
            ProgressEntry(goalID: sampleGoals[1].id, value: 1, recordedAt: ago(0, 9)),
            ProgressEntry(goalID: sampleGoals[1].id, value: 1, recordedAt: ago(0, 14)),
            ProgressEntry(goalID: sampleGoals[2].id, value: 25 * 60, recordedAt: ago(0, 20)),
            ProgressEntry(goalID: sampleGoals[2].id, value: 25 * 60, recordedAt: ago(1, 20)),
            ProgressEntry(goalID: sampleGoals[3].id, value: 1, recordedAt: ago(1, 6)),
        ]
    }

    /// Sample conversation so starter communities aren't silent. Fictional.
    public static func sampleMessages(now: Date) -> [CircleMessage] {
        func ago(_ minutes: Double) -> Date {
            now.addingTimeInterval(-minutes * 60)
        }
        return [
            CircleMessage(
                circleID: couchTo5K.id,
                authorID: couchTo5K.ownerID,
                text: "Week 3 starts today: 90 seconds jogging, 90 walking, repeat. Slow is fine!",
                kind: .announcement,
                sentAt: ago(600)
            ),
            CircleMessage(
                circleID: couchTo5K.id,
                authorID: sampleMemberIDs[1],
                text: "Did mine before class. Legs are jelly but I did it 🫠",
                sentAt: ago(240),
                reactions: ["💪": [sampleMemberIDs[0]]]
            ),
            CircleMessage(
                circleID: couchTo5K.id,
                authorID: sampleMemberIDs[0],
                text: "That's the whole game. Proud of you.",
                sentAt: ago(200)
            ),
            CircleMessage(
                circleID: studyLockIn.id,
                authorID: studyLockIn.ownerID,
                text: "Two 50-minute blocks today. Post what you're working on, then go.",
                kind: .announcement,
                sentAt: ago(500)
            ),
            CircleMessage(
                circleID: studyLockIn.id,
                authorID: sampleMemberIDs[2],
                text: "Korean vocab + one chapter of stats. Back in 50.",
                sentAt: ago(120),
                reactions: ["🔥": [sampleMemberIDs[1]]]
            ),
            CircleMessage(
                circleID: languageLearners.id,
                authorID: sampleMemberIDs[2],
                text: "Anyone want to trade voice notes this week?",
                sentAt: ago(90)
            ),
        ]
    }

    /// Sample sponsored and platform challenges. Sponsors here are invented and flagged `isFictional`; no real partnership exists.
    public static func sampleSponsoredChallenges(now: Date) -> [SponsoredChallenge] {
        let start = Calendar.current.startOfDay(for: now).addingTimeInterval(-3 * 86_400)
        return [
            SponsoredChallenge(
                id: SponsoredChallengeID(UUID(uuidString: "30000000-0000-4000-8000-000000000001")!),
                title: "30-Day Reading Sprint",
                summary: "Read 300 pages in 30 days. Any book, any pace.",
                category: .reading,
                metric: .quantity(unitLabel: "pages"),
                targetValue: 300,
                startsAt: start,
                endsAt: start.addingTimeInterval(30 * 86_400),
                sponsor: Sponsor(
                    name: "Paper Lantern Books",
                    blurb: "An independent bookshop that loves a dog-eared page.",
                    isFictional: true
                ),
                reward: ChallengeReward(title: "15% off your next book", detail: "One code per finisher. Sample reward for development."),
                emoji: "📚"
            ),
            SponsoredChallenge(
                id: SponsoredChallengeID(UUID(uuidString: "30000000-0000-4000-8000-000000000002")!),
                title: "Ship It: 10 Coding Sessions",
                summary: "Ten focused coding sessions in three weeks.",
                category: .programming,
                metric: .count(unitLabel: "sessions"),
                targetValue: 10,
                startsAt: start,
                endsAt: start.addingTimeInterval(21 * 86_400),
                sponsor: Sponsor(name: "Northwind Dev Tools", blurb: "Editor plugins for people who ship.", isFictional: true),
                reward: ChallengeReward(title: "3 months of Pro, free", detail: "Sample reward for development."),
                emoji: "💻"
            ),
            SponsoredChallenge(
                id: SponsoredChallengeID(UUID(uuidString: "30000000-0000-4000-8000-000000000003")!),
                title: "Campus Lock-In Week",
                summary: "Five hours of focused study in seven days.",
                category: .education,
                metric: .duration,
                targetValue: 5 * 3600,
                startsAt: start,
                endsAt: start.addingTimeInterval(10 * 86_400),
                emoji: "🎓"
            ),
        ]
    }

    /// Sample clips: no footage, flagged `isSample`, authored by the fictional sample members.
    public static func sampleClips(now: Date) -> [VideoPost] {
        func ago(_ hours: Double) -> Date {
            now.addingTimeInterval(-hours * 3600)
        }
        return [
            VideoPost(
                id: VideoPostID(UUID(uuidString: "40000000-0000-4000-8000-000000000001")!),
                authorID: sampleMemberIDs[1],
                caption: "Day 12 of learning guitar. Finally got the F chord to ring out.",
                journey: JourneyTemplate(
                    title: "Practice 20 minutes a day",
                    category: .music,
                    target: GoalTarget(metric: .duration, value: 20 * 60, cadence: .daily),
                    milestones: ["First full week", "Play one song start to finish"]
                ),
                likedBy: [sampleMemberIDs[0], sampleMemberIDs[2]],
                createdAt: ago(3),
                isSample: true
            ),
            VideoPost(
                id: VideoPostID(UUID(uuidString: "40000000-0000-4000-8000-000000000002")!),
                authorID: sampleMemberIDs[0],
                caption: "Week 3 of Couch to 5K. Ran 8 minutes without stopping!",
                journey: JourneyTemplate(
                    title: "Run 3 times a week",
                    category: .fitness,
                    target: GoalTarget(metric: .count(unitLabel: "runs"), value: 3, cadence: .weekly)
                ),
                circleID: couchTo5K.id,
                likedBy: [sampleMemberIDs[1]],
                createdAt: ago(9),
                isSample: true
            ),
            VideoPost(
                id: VideoPostID(UUID(uuidString: "40000000-0000-4000-8000-000000000003")!),
                authorID: sampleMemberIDs[2],
                caption: "My sketchbook after 30 days of one drawing a day.",
                journey: JourneyTemplate(title: "Create something every day", category: .creative, target: .completion(cadence: .daily)),
                circleID: sketchDaily.id,
                createdAt: ago(20),
                isSample: true
            ),
        ]
    }
}
