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

    /// Circles the sample user belongs to.
    public static let memberCircles: [Circle] = [morningRunners, languageLearners]
    /// Circles surfaced in Explore.
    public static let discoverableCircles: [Circle] = [languageLearners, debtFree, sketchDaily]
}
