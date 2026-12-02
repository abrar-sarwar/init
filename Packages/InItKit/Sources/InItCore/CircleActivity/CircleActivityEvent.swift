import Foundation

/// What a circle's feed can say. Deliberately small: every kind is an accomplishment or an arrival,
/// never a number about someone's body.
public enum CircleActivityKind: String, Sendable, Codable, CaseIterable, Hashable, Identifiable {
    case memberCompletedCommitment
    case milestoneReached
    case challengeStarted
    case challengeCompleted
    case achievementUnlocked
    case focusSessionCompleted
    case memberJoined

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .memberCompletedCommitment: "Kept a commitment"
        case .milestoneReached: "Circle milestones"
        case .challengeStarted: "Challenges starting"
        case .challengeCompleted: "Challenges completed"
        case .achievementUnlocked: "Achievements"
        case .focusSessionCompleted: "Shared focus sessions"
        case .memberJoined: "New members"
        }
    }

    /// Kinds that are about the circle as a whole, so they say nothing about any one person.
    public var isAboutTheCircle: Bool {
        switch self {
        case .milestoneReached, .challengeStarted, .challengeCompleted: true
        default: false
        }
    }
}

/// One thing that happened in a circle. This type has NO field for a health value, an amount, a
/// measurement or a target: there is nowhere to put one, by design (tested by reflection).
/// `title` is only ever a commitment's name or an achievement's name, capped and trimmed.
public struct CircleActivityEvent: Identifiable, Sendable, Codable, Hashable {
    public static let maxTitleLength = 80
    public static let milestonePercents = [25, 50, 75, 100]

    public let id: UUID
    public let circleID: CircleID
    public let kind: CircleActivityKind
    /// Who it is about. `nil` for circle-wide events and for people whose account is gone.
    public let actorID: UserID?
    /// Sending the same key twice is the same event. Unique per circle.
    public let idempotencyKey: String
    public let occurredAt: Date
    public let commitmentID: GroupCommitmentID?
    public let title: String?
    public let milestonePercent: Int?
    public let achievementID: String?

    public init(
        id: UUID? = nil,
        circleID: CircleID,
        kind: CircleActivityKind,
        actorID: UserID?,
        idempotencyKey: String,
        occurredAt: Date,
        commitmentID: GroupCommitmentID? = nil,
        title: String? = nil,
        milestonePercent: Int? = nil,
        achievementID: String? = nil
    ) {
        // Events are keyed by their facts, so every device derives the same id; a server-assigned id wins.
        self.id = id ?? StableID.uuid("circle-event|\(circleID)|\(idempotencyKey)")
        self.circleID = circleID
        self.kind = kind
        self.actorID = actorID
        self.idempotencyKey = idempotencyKey
        self.occurredAt = occurredAt
        self.commitmentID = commitmentID
        self.title = Self.cleaned(title)
        self.milestonePercent = milestonePercent.flatMap { Self.milestonePercents.contains($0) ? $0 : nil }
        self.achievementID = achievementID.map { String($0.prefix(64)) }
    }

    /// A circle's own achievement (`circle-...`). About the circle, never about one person.
    public var isCircleAchievement: Bool {
        kind == .achievementUnlocked && actorID == nil && achievementID?.hasPrefix("circle-") == true
    }

    static func cleaned(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(maxTitleLength))
    }

    // MARK: Builders (the ones the rest of the app should call)

    /// A commitment's name is shared only when its numbers may be: a personal-only metric (sleep, weight,
    /// calories) is announced without its name, as "kept a commitment".
    private static func shareableName(_ commitment: GroupCommitment) -> String? {
        commitment.metric.sharing == .personalOnly ? nil : commitment.title
    }

    public static func memberCompleted(_ commitment: GroupCommitment, circleID: CircleID, member: UserID, day: LocalDay, at: Date) -> Self {
        Self(
            circleID: circleID, kind: .memberCompletedCommitment, actorID: member,
            idempotencyKey: "completed|\(commitment.id)|\(member)|\(day.key)", occurredAt: at,
            commitmentID: commitment.id, title: shareableName(commitment)
        )
    }

    public static func milestone(
        _ commitment: GroupCommitment,
        circleID: CircleID,
        percent: Int,
        periodStart: LocalDay?,
        at: Date
    ) -> Self {
        Self(
            circleID: circleID, kind: .milestoneReached, actorID: nil,
            idempotencyKey: "milestone|\(commitment.id)|\(periodStart?.key ?? "all")|\(percent)", occurredAt: at,
            commitmentID: commitment.id, title: shareableName(commitment), milestonePercent: percent
        )
    }

    public static func challengeStarted(_ commitment: GroupCommitment, circleID: CircleID, at: Date) -> Self {
        Self(
            circleID: circleID, kind: .challengeStarted, actorID: nil, idempotencyKey: "started|\(commitment.id)", occurredAt: at,
            commitmentID: commitment.id, title: shareableName(commitment)
        )
    }

    public static func challengeCompleted(_ commitment: GroupCommitment, circleID: CircleID, at: Date) -> Self {
        Self(
            circleID: circleID, kind: .challengeCompleted, actorID: nil, idempotencyKey: "finished|\(commitment.id)", occurredAt: at,
            commitmentID: commitment.id, title: shareableName(commitment)
        )
    }

    /// Takes the achievement's id and title and nothing else.
    public static func achievementUnlocked(circleID: CircleID, member: UserID, achievementID: String, title: String, at: Date) -> Self {
        Self(
            circleID: circleID, kind: .achievementUnlocked, actorID: member,
            idempotencyKey: "achievement|\(achievementID)|\(member)", occurredAt: at, title: title, achievementID: achievementID
        )
    }

    /// A circle earned an achievement. Carries the achievement's id and title only: no member, no count.
    public static func circleAchievementUnlocked(circleID: CircleID, achievementID: String, title: String, at: Date) -> Self {
        Self(
            circleID: circleID, kind: .achievementUnlocked, actorID: nil,
            idempotencyKey: "circle-achievement|\(achievementID)", occurredAt: at, title: title, achievementID: achievementID
        )
    }

    public static func focusSessionCompleted(circleID: CircleID, member: UserID, sessionID: UUID, at: Date) -> Self {
        Self(
            circleID: circleID,
            kind: .focusSessionCompleted,
            actorID: member,
            idempotencyKey: "focus|\(sessionID)|\(member)",
            occurredAt: at
        )
    }

    public static func memberJoined(circleID: CircleID, member: UserID, at: Date) -> Self {
        Self(circleID: circleID, kind: .memberJoined, actorID: member, idempotencyKey: "joined|\(member)", occurredAt: at)
    }
}
