import Foundation

// Circle achievements: milestones a circle earns together, as a group (ADR 0020).
//
// The unlock subject is a circle, not a person, so this is a sibling of `AchievementDefinition` (category
// `.circle`) rather than another `AchievementRule` case. A circle unlock is decided on the server
// (`evaluate_circle_achievements`, migration 0023) from derived daily contributions; `CircleAchievementEvaluator`
// is the same rules as a pure function, used for the on-device store, for progress, and as the contract the SQL is
// tested against. Nothing here shames: a day that was not kept is never named, a rest day or a pause is neutral.

/// The numbers every circle rule shares. One place, so the Swift evaluator, the SQL function and the tests agree.
public enum CircleAchievementThresholds {
    /// A day counts as "steady" when at least 60% of the members expected that day kept it (kept * 5 >= expected * 3).
    /// 60% because with two members only "both" qualifies, with three or four "all but one" does, and no circle needs to be perfect.
    public static let steadyNumerator = 3
    public static let steadyDenominator = 5
    /// A member's contributions to a commitment only count when they kept it on this many distinct days. A single
    /// afternoon of taps (alone or with a second account) is not "a circle doing something together".
    public static let minimumKeptDaysPerMember = 3
    /// People with that many real days a commitment needs before it counts at all.
    public static let minimumMembersPerCommitment = 2
    /// A commitment's first countable day starts at least this long after it was created (hours).
    public static let creationLeadHours = 24
    /// A member whose value sits exactly at the server's per-day ceiling on this many days has all of that
    /// commitment's contributions ignored: the ceiling is a bound, not a measurement.
    public static let ceilingDaysThatDisqualify = 3
    /// Days with nothing kept anywhere in the circle before a return is a "found your rhythm again".
    public static let quietGapDays = 5
    /// The return counts when it happens within this many days (the first kept day and the two after it).
    public static let returnWindowDays = 3
    /// "Everyone in" and the thirty-day run need this many real members; the others need two.
    public static let minimumMembersForBigRules = 3
    public static let minimumMembersForSmallRules = 2

    public static func isSteady(kept: Int, expected: Int) -> Bool {
        expected > 0 && kept * steadyDenominator >= expected * steadyNumerator
    }
}

public enum CircleAchievementRule: String, Sendable, Codable, Hashable, CaseIterable {
    /// A commitment of the circle was completed (Together: shared target reached; Side by side and Friendly
    /// competition: its last day passed and the group was steady across it).
    case firstCommitmentCompleted
    /// A day on which every member expected in one commitment kept it (at least three members).
    case everyoneKeptADay
    /// A run of steady circle days (rest days and pauses are neutral, never a miss).
    case steadyRun
    /// Kept member-days (a member's kept day in Together or Side by side) added up across the circle.
    case keptMemberDays
    /// A steady return within three days after five or more days with nothing kept.
    case foundRhythmAgain
}

/// One circle achievement. Data, versioned, with a stable id.
public struct CircleAchievementDefinition: Identifiable, Sendable, Codable, Hashable {
    public let id: AchievementID
    /// Bumped whenever the rule or target changes. An unlock is kept at every version.
    public let version: Int
    public let title: String
    public let detail: String
    /// Selects the badge artwork (drawn by the design system). Stable, never shown.
    public let artworkID: String
    public let rarity: AchievementRarity
    /// Days, member-days or 1, depending on the rule.
    public let target: Int
    public let rule: CircleAchievementRule
    /// Real members (with `minimumKeptDaysPerMember` kept days) the rule needs before it can unlock.
    public let minimumMembers: Int
    /// `CosmeticRef.description` ("decoration:fireflies") of the pod decoration the circle receives, if any.
    public let rewardID: String?
    /// What Milo says. Warm, short, never a comparison and never a mention of what was missed.
    public let miloLine: String

    public init(
        id: AchievementID,
        version: Int = 1,
        title: String,
        detail: String,
        artworkID: String,
        rarity: AchievementRarity,
        target: Int,
        rule: CircleAchievementRule,
        minimumMembers: Int = CircleAchievementThresholds.minimumMembersForSmallRules,
        rewardID: String? = nil,
        miloLine: String
    ) {
        self.id = id
        self.version = version
        self.title = title
        self.detail = detail
        self.artworkID = artworkID
        self.rarity = rarity
        self.target = target
        self.rule = rule
        self.minimumMembers = minimumMembers
        self.rewardID = rewardID
        self.miloLine = miloLine
    }
}

public extension AchievementID {
    static let circleFirstCommitment = AchievementID("circle-first-commitment")
    static let circleEveryoneIn = AchievementID("circle-everyone-in")
    static let circleSteadyWeek = AchievementID("circle-steady-week")
    static let circleSteadyMonth = AchievementID("circle-steady-month")
    static let circleDays25 = AchievementID("circle-days-25")
    static let circleDays100 = AchievementID("circle-days-100")
    static let circleDays500 = AchievementID("circle-days-500")
    static let circleDays1000 = AchievementID("circle-days-1000")
    static let circleFoundRhythm = AchievementID("circle-found-rhythm")
}

public enum CircleAchievementCatalog {
    /// Every circle achievement. The conditions are tested at the boundary (target - 1 does not unlock, target does).
    public static let definitions: [CircleAchievementDefinition] = [
        // The first commitment of the circle that is completed (see `CircleAchievementRule.firstCommitmentCompleted`).
        CircleAchievementDefinition(
            id: .circleFirstCommitment, title: "First one together",
            detail: "Your circle completed its first commitment together.",
            artworkID: "circle-first", rarity: .common, target: 1, rule: .firstCommitmentCompleted,
            miloLine: "Your circle did it. That's the first of many."
        ),
        // A day when every member expected in one commitment kept it; three or more members.
        CircleAchievementDefinition(
            id: .circleEveryoneIn, title: "Everyone in",
            detail: "Everyone in a commitment kept their day, on the same day.",
            artworkID: "circle-all-in", rarity: .uncommon, target: 1, rule: .everyoneKeptADay,
            minimumMembers: CircleAchievementThresholds.minimumMembersForBigRules,
            miloLine: "All of you, on one day. What a pod."
        ),
        // Seven steady circle days. Neutral days (rest, pauses) neither add nor break.
        CircleAchievementDefinition(
            id: .circleSteadyWeek, title: "A steady week",
            detail: "Your circle kept a steady rhythm for seven days.",
            artworkID: "circle-week", rarity: .uncommon, target: 7, rule: .steadyRun,
            rewardID: "decoration:fireflies",
            miloLine: "Seven steady days. Fireflies are coming to your pod."
        ),
        // Thirty steady circle days; three or more members.
        CircleAchievementDefinition(
            id: .circleSteadyMonth, title: "A steady month",
            detail: "Your circle kept a steady rhythm for thirty days.",
            artworkID: "circle-month", rarity: .rare, target: 30, rule: .steadyRun,
            minimumMembers: CircleAchievementThresholds.minimumMembersForBigRules,
            rewardID: "decoration:lanterns",
            miloLine: "Thirty days of showing up together. Lanterns for the pod."
        ),
        // Collective kept member-days: 25 / 100 / 500 / 1000, in Together and Side by side commitments.
        CircleAchievementDefinition(
            id: .circleDays25, title: "Twenty-five good days",
            detail: "Your circle has kept 25 days together, added up across everyone.",
            artworkID: "circle-days-25", rarity: .common, target: 25, rule: .keptMemberDays,
            miloLine: "Twenty-five days, one pod."
        ),
        CircleAchievementDefinition(
            id: .circleDays100, title: "A hundred good days",
            detail: "Your circle has kept 100 days together, added up across everyone.",
            artworkID: "circle-days-100", rarity: .uncommon, target: 100, rule: .keptMemberDays,
            miloLine: "A hundred days, grown together."
        ),
        CircleAchievementDefinition(
            id: .circleDays500, title: "Five hundred good days",
            detail: "Your circle has kept 500 days together, added up across everyone.",
            artworkID: "circle-days-500", rarity: .rare, target: 500, rule: .keptMemberDays,
            miloLine: "Five hundred days. This is a whole grove."
        ),
        CircleAchievementDefinition(
            id: .circleDays1000, title: "A thousand good days",
            detail: "Your circle has kept 1,000 days together, added up across everyone.",
            artworkID: "circle-days-1000", rarity: .epic, target: 1000, rule: .keptMemberDays,
            miloLine: "A thousand days together. Look how far the garden has come."
        ),
        // After five or more quiet days, half the members kept a day within three days of coming back.
        CircleAchievementDefinition(
            id: .circleFoundRhythm, title: "Found your rhythm again",
            detail: "Your circle came back together and found its rhythm again.",
            artworkID: "circle-rhythm", rarity: .uncommon, target: 1, rule: .foundRhythmAgain,
            miloLine: "You found your rhythm again."
        ),
    ]

    /// Pod decorations (`"fireflies"`) only a circle that earned them can wear: the editor offers the rest freely.
    public static var earnedDecorationIDs: Set<String> {
        Set(definitions.compactMap { $0.rewardID.map { String($0.drop(while: { $0 != ":" }).dropFirst()) } })
    }

    public static func definition(_ id: AchievementID) -> CircleAchievementDefinition? {
        definitions.first { $0.id == id }
    }

    /// The first definition of a rule's ladder the circle has not unlocked yet, lowest target first.
    public static func next(after unlocked: Set<AchievementID>) -> CircleAchievementDefinition? {
        definitions.first { !unlocked.contains($0.id) }
    }
}
