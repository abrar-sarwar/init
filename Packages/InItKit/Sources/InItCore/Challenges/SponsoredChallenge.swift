import Foundation

public typealias SponsoredChallengeID = Identifier<SponsoredChallenge>

/// A brand backing a challenge. Always disclosed to the user.
public struct Sponsor: Sendable, Codable, Hashable {
    public var name: String
    public var blurb: String
    /// Fictional sponsors used in development are labelled so nobody mistakes them for real partners.
    public var isFictional: Bool

    public init(name: String, blurb: String, isFictional: Bool = false) {
        self.name = name
        self.blurb = blurb
        self.isFictional = isFictional
    }
}

public struct ChallengeReward: Sendable, Codable, Hashable {
    public var title: String
    public var detail: String

    public init(title: String, detail: String) {
        self.title = title
        self.detail = detail
    }
}

/// An optional, time-boxed objective anyone can opt into. Sponsored challenges are the business
/// model; they never gate core features and are never offered for sensitive categories.
public struct SponsoredChallenge: Identifiable, Sendable, Codable, Hashable {
    public let id: SponsoredChallengeID
    public var title: String
    public var summary: String
    public var category: GoalCategory
    /// What a participant commits to between `startsAt` and `endsAt` (a cumulative total).
    public var metric: GoalMetric
    public var targetValue: Double
    public var startsAt: Date
    public var endsAt: Date
    public var sponsor: Sponsor?
    public var reward: ChallengeReward?
    /// Legacy. Sponsored challenges are drawn with their category's symbol; see `symbolName`.
    /// Kept so saved campaigns still decode.
    public var emoji: String

    public init(
        id: SponsoredChallengeID = SponsoredChallengeID(),
        title: String,
        summary: String,
        category: GoalCategory,
        metric: GoalMetric,
        targetValue: Double,
        startsAt: Date,
        endsAt: Date,
        sponsor: Sponsor? = nil,
        reward: ChallengeReward? = nil,
        emoji: String = ""
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.category = category
        self.metric = metric
        self.targetValue = targetValue
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.sponsor = sponsor
        self.reward = reward
        self.emoji = emoji
    }

    /// The SF Symbol this challenge is drawn with.
    public var symbolName: String {
        category.symbolName
    }

    public var isSponsored: Bool {
        sponsor != nil
    }

    /// Sponsorship is never allowed on sensitive categories (health-adjacent, money, recovery, sleep).
    public var isValid: Bool {
        !(isSponsored && category.isSensitiveByDefault) && targetValue > 0 && endsAt > startsAt
    }

    public func isOpen(at date: Date) -> Bool {
        date >= startsAt && date < endsAt
    }

    /// The personal goal a participant gets. Private by default like every goal.
    public func makeGoal(ownerID: UserID, now: Date) -> Goal {
        Goal(
            ownerID: ownerID,
            title: title,
            detail: isSponsored ? "Challenge sponsored by \(sponsor?.name ?? "")" : "Community challenge",
            category: category,
            target: GoalTarget(metric: metric, value: targetValue, cadence: .total(deadline: endsAt)),
            createdAt: now
        )
    }
}

public struct SponsoredParticipation: Sendable, Codable, Hashable {
    public let challengeID: SponsoredChallengeID
    public let userID: UserID
    public let goalID: GoalID
    public let joinedAt: Date
    public var redeemedAt: Date?
    public var rewardCode: String?

    public init(
        challengeID: SponsoredChallengeID,
        userID: UserID,
        goalID: GoalID,
        joinedAt: Date,
        redeemedAt: Date? = nil,
        rewardCode: String? = nil
    ) {
        self.challengeID = challengeID
        self.userID = userID
        self.goalID = goalID
        self.joinedAt = joinedAt
        self.redeemedAt = redeemedAt
        self.rewardCode = rewardCode
    }
}

public enum SponsoredChallengeError: Error, Sendable, Hashable, LocalizedError {
    case closed
    case notJoined
    case notComplete
    case alreadyRedeemed
    case noReward

    public var errorDescription: String? {
        switch self {
        case .closed: "This challenge isn't open right now."
        case .notJoined: "Join the challenge first."
        case .notComplete: "Finish the challenge to unlock the reward."
        case .alreadyRedeemed: "You've already claimed this reward."
        case .noReward: "This challenge has no reward."
        }
    }
}

/// Opt-in challenges and their rewards. Local in development; Supabase with privacy-separated
/// sponsor analytics later (roadmap phase 10). Sponsors never see individual participants.
public protocol SponsoredChallengeRepository: Sendable {
    func challenges() async throws -> [SponsoredChallenge]
    func participation(in challengeID: SponsoredChallengeID, userID: UserID) async -> SponsoredParticipation?
    func participantCount(for challengeID: SponsoredChallengeID) async -> Int
    /// Creates the participant's personal goal and records the opt-in. Idempotent.
    func join(challengeID: SponsoredChallengeID, userID: UserID, now: Date) async throws -> SponsoredParticipation
    /// Leaves the challenge. The personal goal is archived, not deleted, so history is kept.
    func leave(challengeID: SponsoredChallengeID, userID: UserID) async throws
    /// Issues the reward exactly once, and only when `isComplete` was verified by the caller's progress engine
    /// against the repository's own entries.
    func redeem(challengeID: SponsoredChallengeID, userID: UserID, now: Date) async throws -> SponsoredParticipation
}
