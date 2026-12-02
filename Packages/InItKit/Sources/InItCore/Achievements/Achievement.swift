import Foundation

/// Stable identifier of an achievement. Raw strings so the catalog can grow without migrations.
public struct AchievementID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String {
        rawValue
    }

    public static let firstGoal = AchievementID("first-goal")
    /// Given when onboarding is finished, and claimed on the reveal that follows. See `FirstLeaf`.
    public static let firstLeaf = AchievementID("first-leaf")
    public static let firstCommitment = AchievementID("first-commitment")
    public static let firstCircle = AchievementID("first-circle")
    public static let firstChallenge = AchievementID("first-challenge")
    public static let sevenDays = AchievementID("seven-days")
    public static let firstFocusSession = AchievementID("first-focus-session")
    public static let firstSharedJourney = AchievementID("first-shared-journey")
    public static let firstContribution = AchievementID("first-contribution")
    public static let challengeFinisher = AchievementID("challenge-finisher")
}

/// A milestone worth celebrating. Achievements only ever add: there is no way to lose one, and
/// nothing here counts consecutive days, so a rest day never costs anything.
public struct Achievement: Identifiable, Sendable, Hashable {
    public let id: AchievementID
    public let title: String
    public let detail: String
    public let symbolName: String
    /// How many of `AchievementStats[keyPath]` it takes.
    public let threshold: Int
    let measure: @Sendable (AchievementStats) -> Int

    public static func == (lhs: Achievement, rhs: Achievement) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// Progress toward this achievement, capped at the threshold.
    public func progress(_ stats: AchievementStats) -> Int {
        min(threshold, max(0, measure(stats)))
    }

    public func isEarned(_ stats: AchievementStats) -> Bool {
        measure(stats) >= threshold
    }
}

extension Achievement {
    /// A catalog entry as the display-only shape older screens (notifications, activity log) read.
    init(definition: AchievementDefinition) {
        self.init(
            id: definition.id, title: definition.title, detail: definition.detail, symbolName: definition.symbolName,
            threshold: definition.target, measure: { _ in 0 }
        )
    }
}

/// Plain counts the achievement rules read. Assembled from the user's own data by the app; the
/// engine never sees goal titles, health samples or locations.
public struct AchievementStats: Sendable, Hashable {
    public var goalsCreated: Int
    /// Commitment periods (days, weeks or one-off targets) in which the target was met.
    public var commitmentsCompleted: Int
    public var circlesJoined: Int
    public var challengesJoined: Int
    public var challengesCompleted: Int
    /// Distinct calendar days with at least one recorded progress entry. Not consecutive.
    public var activeDays: Int
    public var focusSessions: Int
    public var sharedJourneys: Int
    public var communityContributions: Int

    public init(
        goalsCreated: Int = 0,
        commitmentsCompleted: Int = 0,
        circlesJoined: Int = 0,
        challengesJoined: Int = 0,
        challengesCompleted: Int = 0,
        activeDays: Int = 0,
        focusSessions: Int = 0,
        sharedJourneys: Int = 0,
        communityContributions: Int = 0
    ) {
        self.goalsCreated = goalsCreated
        self.commitmentsCompleted = commitmentsCompleted
        self.circlesJoined = circlesJoined
        self.challengesJoined = challengesJoined
        self.challengesCompleted = challengesCompleted
        self.activeDays = activeDays
        self.focusSessions = focusSessions
        self.sharedJourneys = sharedJourneys
        self.communityContributions = communityContributions
    }

    /// Counts from goals and entries alone. Social counts are filled in by the caller.
    public static func progressStats(goals: [Goal], entries: [ProgressEntry], calendar: Calendar, now: Date) -> AchievementStats {
        let valid = entries.filter { $0.recordedAt <= now && $0.value > 0 }
        let days = Set(valid.map { calendar.startOfDay(for: $0.recordedAt) })
        var completed = 0
        for goal in goals where !goal.target.isLimit {
            let own = valid.filter { $0.goalID == goal.id && $0.recordedAt >= goal.startDate }
            switch goal.target.cadence {
            case .daily:
                completed += metPeriods(own, target: goal.target.value) { calendar.startOfDay(for: $0) }
            case .weekly:
                completed += metPeriods(own, target: goal.target.value) {
                    calendar.dateInterval(of: .weekOfYear, for: $0)?.start ?? calendar.startOfDay(for: $0)
                }
            case .monthly:
                completed += metPeriods(own, target: goal.target.value) {
                    calendar.dateInterval(of: .month, for: $0)?.start ?? calendar.startOfDay(for: $0)
                }
            case let .total(deadline):
                let counted = own.filter { deadline == nil || $0.recordedAt < deadline! }
                if counted.reduce(0, { $0 + $1.value }) >= goal.target.value {
                    completed += 1
                }
            }
        }
        return AchievementStats(
            goalsCreated: goals.count,
            commitmentsCompleted: completed,
            activeDays: days.count,
            focusSessions: valid.filter { $0.source == .timer }.count
        )
    }

    private static func metPeriods(_ entries: [ProgressEntry], target: Double, bucket: (Date) -> Date) -> Int {
        var totals: [Date: Double] = [:]
        for entry in entries {
            totals[bucket(entry.recordedAt), default: 0] += entry.value
        }
        return totals.values.filter { $0 >= target }.count
    }
}

public struct EarnedAchievement: Sendable, Hashable, Codable, Identifiable {
    public let achievementID: AchievementID
    public let earnedAt: Date
    public var id: AchievementID {
        achievementID
    }

    public init(achievementID: AchievementID, earnedAt: Date) {
        self.achievementID = achievementID
        self.earnedAt = earnedAt
    }
}

public enum AchievementCatalog {
    public static let all: [Achievement] = [
        // Given by finishing onboarding, not by a count: nothing here ever measures it.
        Achievement(
            id: .firstLeaf, title: "The First Leaf", detail: "Every great journey starts with a little growth.",
            symbolName: "leaf.fill", threshold: 1, measure: { _ in 0 }
        ),
        Achievement(
            id: .firstGoal, title: "First step", detail: "Create your first goal.",
            symbolName: "flag.fill", threshold: 1, measure: \.goalsCreated
        ),
        Achievement(
            id: .firstCommitment, title: "Showed up", detail: "Meet a commitment for the first time.",
            symbolName: "checkmark.seal.fill", threshold: 1, measure: \.commitmentsCompleted
        ),
        Achievement(
            id: .firstFocusSession, title: "Deep focus", detail: "Finish a focus session with the timer.",
            symbolName: "timer", threshold: 1, measure: \.focusSessions
        ),
        Achievement(
            id: .sevenDays, title: "Seven days in", detail: "Make progress on seven different days. They don't need to be in a row.",
            symbolName: "calendar", threshold: 7, measure: \.activeDays
        ),
        Achievement(
            id: .firstCircle, title: "Found your people", detail: "Join or start a circle.",
            symbolName: "person.3.fill", threshold: 1, measure: \.circlesJoined
        ),
        Achievement(
            id: .firstChallenge, title: "Game on", detail: "Join your first challenge.",
            symbolName: "trophy.fill", threshold: 1, measure: \.challengesJoined
        ),
        Achievement(
            id: .firstContribution, title: "Team player", detail: "Add progress to a shared challenge.",
            symbolName: "hands.clap.fill", threshold: 1, measure: \.communityContributions
        ),
        Achievement(
            id: .challengeFinisher, title: "Finisher", detail: "See a challenge through to the end.",
            symbolName: "medal.fill", threshold: 1, measure: \.challengesCompleted
        ),
        Achievement(
            id: .firstSharedJourney, title: "Storyteller", detail: "Share part of your journey.",
            symbolName: "book.pages.fill", threshold: 1, measure: \.sharedJourneys
        ),
    ]

    /// The original nine by their stats rules; any other catalog entry as a display-only value
    /// (its rule is evaluated by `AchievementEvaluator`, not by `measure`).
    public static func achievement(_ id: AchievementID) -> Achievement? {
        all.first { $0.id == id } ?? definition(id).map(Achievement.init(definition:))
    }
}

public enum AchievementEngine {
    /// Achievements in `stats` that are not already in `alreadyEarned`, in catalog order. Deterministic.
    public static func newlyEarned(stats: AchievementStats, alreadyEarned: Set<AchievementID>, now: Date) -> [EarnedAchievement] {
        AchievementCatalog.all
            .filter { !alreadyEarned.contains($0.id) && $0.isEarned(stats) }
            .map { EarnedAchievement(achievementID: $0.id, earnedAt: now) }
    }
}

/// Where earned achievements and unlocked cosmetics live. Local in development; server-owned later,
/// where the server (not the client) decides what has been earned.
public protocol AchievementRepository: Sendable {
    func earned(for userID: UserID) async -> [EarnedAchievement]
    /// Idempotent: recording an achievement twice keeps the first date.
    func record(_ achievements: [EarnedAchievement], for userID: UserID) async
    func ownedCosmetics(for userID: UserID) async -> Set<CosmeticRef>
    /// Idempotent.
    func grant(_ cosmetics: Set<CosmeticRef>, to userID: UserID) async
}
