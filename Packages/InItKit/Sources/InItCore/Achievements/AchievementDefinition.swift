import Foundation

// The versioned achievement model (ADR 0016).
//
// An `AchievementDefinition` is data: a stable id, a version, copy, artwork, a rule and a target.
// Rules are an enum rather than closures so a definition can be encoded, compared, bumped and
// mirrored by the server's `achievement_definitions` table. The `AchievementEvaluator` folds
// `AchievementEvent`s over the rules; nothing here reads a clock, a calendar or a repository.

public enum AchievementCategory: String, Sendable, Codable, CaseIterable, Hashable {
    case consistency
    case social
    case activity
    case productivity
    case personal
    case special
    case seasonal
    case circle

    public var title: String {
        switch self {
        case .consistency: "Consistency"
        case .social: "Together"
        case .activity: "Movement"
        case .productivity: "Focus"
        case .personal: "Personal"
        case .special: "Special"
        case .seasonal: "Seasonal"
        case .circle: "Circles"
        }
    }
}

public enum AchievementRarity: String, Sendable, Codable, CaseIterable, Hashable, Comparable {
    case common
    case uncommon
    case rare
    case epic
    case legendary

    public var title: String {
        rawValue.capitalized
    }

    private var rank: Int {
        switch self {
        case .common: 0
        case .uncommon: 1
        case .rare: 2
        case .epic: 3
        case .legendary: 4
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// Who can see that this achievement was earned. Private is the default for everything
/// health-derived; the person can widen it per achievement.
public enum AchievementVisibility: String, Sendable, Codable, CaseIterable, Hashable {
    case privateOnly = "private"
    case friends
    case circles

    /// Whether a friend can see the unlock.
    public var visibleToFriends: Bool {
        self == .friends
    }
}

/// What kind of people-and-events data a rule counts. Health counters are evaluated on the device
/// only; the server never receives their inputs.
public enum AchievementCounter: String, Sendable, Codable, Hashable, CaseIterable {
    case goalsCreated
    case commitmentsCompleted
    /// Completions of a commitment that is linked to a circle.
    case circleCommitmentsCompleted
    /// Circles joined or created.
    case circlesJoinedOrCreated
    case circlesCreated
    /// A circle the person was in when it was created (founder or first members).
    case circlesAtCreation
    case challengesJoined
    case challengesCompleted
    case collectiveChallengesCompleted
    case challengeContributions
    case journeysShared
    case focusSessions
    /// Distinct calendar days with a focus session.
    case focusDays
    /// Focus sessions of at least 90 minutes.
    case deepFocusSessions
    /// Focus sessions that had at least one other person in the room.
    case sharedFocusSessions
    /// Focus sessions with every other member of a circle who was taking part.
    case wholeCircleFocusSessions
    /// Distinct calendar days with any recorded progress. Not consecutive.
    case activeDays
    /// Distinct calendar days with a verified workout (device-corroborated or attendance-detected).
    case verifiedWorkoutDays
    /// Distinct calendar days with a completion before nine in the morning.
    case earlyMorningDays
    /// Any activity at all (used by launch-window and seasonal rules).
    case anyActivity
}

public enum AchievementSum: String, Sendable, Codable, Hashable, CaseIterable {
    case focusMinutes
    case studyFocusMinutes
    case sharedFocusMinutes
    case sharedStudyFocusMinutes
    case steps
    case distanceMeters
    case flightsClimbed
    case mindfulMinutes
}

public enum MiloMilestoneKind: String, Sendable, Codable, Hashable, CaseIterable {
    /// How many cosmetic items (beyond the free defaults) Milo owns.
    case costumesOwned
    /// Milo's growth stage number (`MiloGrowth`, 1...6), reported once per stage reached.
    case growthStage
}

public enum AchievementRule: Sendable, Codable, Hashable {
    /// Number of distinct qualifying events (or days).
    case count(AchievementCounter)
    /// Longest run of consecutive scheduled days, as reported by `consistencyMilestoneReached`.
    /// Rest days are skipped by the publisher, never counted as a miss.
    case streak
    /// Running total of a quantity. Daily health totals count each day once, at its highest value.
    case sum(AchievementSum)
    /// Encouragements to distinct people, at most `dailyCap` people per day.
    case encouragement(dailyCap: Int)
    /// A completion of a daily commitment after at least `gapDays` days with none.
    case comeback(gapDays: Int)
    case milo(MiloMilestoneKind)
    /// Sessions focused with the same person, counting the person with the most (Study Buddies).
    case partnerSessions
}

/// A date range in which a rule's events count. Data, so a season or an annual achievement is a
/// catalog row, not code.
public struct AchievementWindow: Sendable, Codable, Hashable {
    public let start: Date
    public let end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    /// Half-open: the start belongs to the window, the end does not.
    public func contains(_ date: Date) -> Bool {
        date >= start && date < end
    }
}

public struct AchievementDefinition: Identifiable, Sendable, Codable, Hashable {
    public let id: AchievementID
    /// Bumped whenever the rule or target changes. An unlock is kept at every version.
    public let version: Int
    public let title: String
    public let detail: String
    /// Selects the badge artwork family (drawn by the design system). Stable, never shown.
    public let artworkID: String
    /// SF Symbol kept for compact surfaces (notifications, activity log).
    public let symbolName: String
    public let category: AchievementCategory
    public let rarity: AchievementRarity
    public let target: Int
    public let rule: AchievementRule
    public let defaultVisibility: AchievementVisibility
    /// `CosmeticRef.description` ("slot:id") of the cosmetic this hands out, when there is one.
    public let rewardID: String?
    public let window: AchievementWindow?
    /// True when the server can check this against real data (circle membership, challenge results).
    public let serverEligible: Bool
    /// True when the inputs are health data. Evaluated locally only; shared only as the unlock.
    public let healthDerived: Bool
    /// What Milo says when it unlocks. Short, warm, never a comparison.
    public let miloLine: String

    public init(
        id: AchievementID,
        version: Int = 1,
        title: String,
        detail: String,
        artworkID: String,
        symbolName: String,
        category: AchievementCategory,
        rarity: AchievementRarity,
        target: Int,
        rule: AchievementRule,
        defaultVisibility: AchievementVisibility = .friends,
        rewardID: String? = nil,
        window: AchievementWindow? = nil,
        serverEligible: Bool = false,
        healthDerived: Bool = false,
        miloLine: String = "You did that."
    ) {
        self.id = id
        self.version = version
        self.title = title
        self.detail = detail
        self.artworkID = artworkID
        self.symbolName = symbolName
        self.category = category
        self.rarity = rarity
        self.target = target
        self.rule = rule
        self.defaultVisibility = healthDerived ? .privateOnly : defaultVisibility
        self.rewardID = rewardID
        self.window = window
        self.serverEligible = serverEligible
        self.healthDerived = healthDerived
        self.miloLine = miloLine
    }
}

/// An achievement that has been earned. Never removed.
public struct AchievementUnlock: Sendable, Codable, Hashable, Identifiable {
    public let achievementID: AchievementID
    /// The time of the event that crossed the threshold, not the time it was noticed.
    public var unlockedAt: Date
    /// The definition version that was current when it was first earned.
    public let definitionVersion: Int
    public var visibility: AchievementVisibility

    public var id: AchievementID {
        achievementID
    }

    /// Stable per achievement: submitting the same unlock twice is one unlock on the server.
    public var idempotencyKey: String {
        "unlock:\(achievementID.rawValue)"
    }

    public init(achievementID: AchievementID, unlockedAt: Date, definitionVersion: Int, visibility: AchievementVisibility) {
        self.achievementID = achievementID
        self.unlockedAt = unlockedAt
        self.definitionVersion = definitionVersion
        self.visibility = visibility
    }

    public var earned: EarnedAchievement {
        EarnedAchievement(achievementID: achievementID, earnedAt: unlockedAt)
    }
}
