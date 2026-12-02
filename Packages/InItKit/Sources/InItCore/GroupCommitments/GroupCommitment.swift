import Foundation

// Group commitments: people keeping a commitment together (ADR 0017). A commitment IS a group
// challenge row on the server (migration 0012 extended by 0016); `ChallengeID` identifies both, and
// `ChallengeKind` maps one-to-one onto `CommitmentMode`. Nothing here stores a raw health sample:
// what travels is one derived summary per member per day.

public typealias GroupCommitmentID = ChallengeID

/// How a group keeps a commitment.
public enum CommitmentMode: String, Sendable, Codable, CaseIterable, Identifiable {
    /// One shared target. Every member's contributions are summed.
    case together
    /// Each member has their own commitment; the circle sees who kept theirs and how steady the group is.
    case sideBySide
    /// People who opted in are ranked, on metrics that are safe to compare. Nothing else.
    case competitive

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .together: "Together"
        case .sideBySide: "Side by side"
        case .competitive: "Friendly competition"
        }
    }

    public var detail: String {
        switch self {
        case .together: "Everyone adds to one shared target."
        case .sideBySide: "Everyone keeps their own commitment. The circle sees who showed up."
        case .competitive: "People who opt in are ranked on things that are safe to compare."
        }
    }

    public var challengeKind: ChallengeKind {
        switch self {
        case .together: .collective
        case .sideBySide: .parallel
        case .competitive: .competitive
        }
    }

    public init(kind: ChallengeKind) {
        switch kind {
        case .collective: self = .together
        case .parallel: self = .sideBySide
        case .competitive: self = .competitive
        }
    }
}

public enum TargetPeriod: String, Sendable, Codable, CaseIterable {
    /// The target is reached once, over the whole commitment.
    case overall
    /// The target is the week's (Monday to Sunday) and starts again each week.
    case weekly
}

public enum GroupCommitmentStatus: String, Sendable, Codable, Hashable {
    case upcoming
    case active
    /// The shared target was reached. Final: later changes never reopen it.
    case completed
    /// The end day passed, or an admin ended it.
    case ended
}

public struct GroupCommitment: Identifiable, Sendable, Codable, Hashable {
    public let id: GroupCommitmentID
    public var circleID: CircleID?
    public let creatorID: UserID
    public var title: String
    public let mode: CommitmentMode
    public let metric: CommitmentMetric
    /// Together: the shared total (per `targetPeriod`). Ignored by the other modes.
    public var sharedTarget: Double
    public var targetPeriod: TargetPeriod
    /// What counts as a kept day, per member, unless they set their own. For done-or-not metrics, 1.
    public var dailyTarget: Double
    /// Days off per week that never count against anyone.
    public var restDaysPerWeek: Int
    /// First and last day, inclusive. Each member's own days: it starts and ends at their midnight.
    public let startDay: LocalDay
    public let endDay: LocalDay
    /// Set once, by the server, when the shared target is first reached. Never cleared.
    public var completedAt: Date?
    /// Set when an admin ends it early.
    public var endedAt: Date?
    public let createdAt: Date

    public static let maxDays = 360

    public init(
        id: GroupCommitmentID = GroupCommitmentID(),
        circleID: CircleID?,
        creatorID: UserID,
        title: String,
        mode: CommitmentMode,
        metric: CommitmentMetric,
        sharedTarget: Double = 0,
        targetPeriod: TargetPeriod = .overall,
        dailyTarget: Double = 1,
        restDaysPerWeek: Int = 1,
        startDay: LocalDay,
        endDay: LocalDay,
        completedAt: Date? = nil,
        endedAt: Date? = nil,
        createdAt: Date = Date(),
        screensKeywords: Bool = true
    ) throws {
        var metric = metric
        if screensKeywords {
            // A title or unit that reads as weight, food, body measurements or sleep can't be ranked, and carries the
            // matching tag (so its numbers stay personal) even when the creator did not choose one.
            let detected = SensitiveMetricTag.detect(in: "\(title) \(metric.unitLabel)")
            if mode == .competitive, !detected.isEmpty {
                throw GroupCommitmentError.rankingRefused(
                    "This looks like it is about weight, food, your body or sleep, so InIt never ranks it. Try together or side by side."
                )
            }
            metric.tags.formUnion(detected)
        }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { throw GroupCommitmentError.invalidValue }
        guard endDay >= startDay, endDay.days(since: startDay) < Self.maxDays else { throw GroupCommitmentError.invalidDates }
        guard (0 ... 6).contains(restDaysPerWeek) else { throw GroupCommitmentError.invalidValue }
        guard dailyTarget.isFinite, dailyTarget > 0 else { throw GroupCommitmentError.invalidTarget }
        if mode == .together {
            guard sharedTarget.isFinite, sharedTarget > 0 else { throw GroupCommitmentError.invalidTarget }
        }
        if mode == .competitive {
            // Hard refusal: weight loss, calorie restriction, sleep and anything personal-only.
            _ = try CompetitiveMetric(metric)
        }
        self.id = id
        self.circleID = circleID
        self.creatorID = creatorID
        self.title = name
        self.mode = mode
        self.metric = metric
        self.sharedTarget = sharedTarget
        self.targetPeriod = targetPeriod
        self.dailyTarget = dailyTarget
        self.restDaysPerWeek = restDaysPerWeek
        self.startDay = startDay
        self.endDay = endDay
        self.completedAt = completedAt
        self.endedAt = endedAt
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case circleID
        case creatorID
        case title
        case mode
        case metric
        case sharedTarget
        case targetPeriod
        case dailyTarget
        case restDaysPerWeek
        case startDay
        case endDay
        case completedAt
        case endedAt
        case createdAt
    }

    /// Decoding re-runs every rule, so a stored or received competitive commitment on a sensitive metric
    /// can never come back to life.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(GroupCommitmentID.self, forKey: .id),
            circleID: c.decodeIfPresent(CircleID.self, forKey: .circleID),
            creatorID: c.decode(UserID.self, forKey: .creatorID),
            title: c.decode(String.self, forKey: .title),
            mode: c.decode(CommitmentMode.self, forKey: .mode),
            metric: c.decode(CommitmentMetric.self, forKey: .metric),
            sharedTarget: c.decode(Double.self, forKey: .sharedTarget),
            targetPeriod: c.decode(TargetPeriod.self, forKey: .targetPeriod),
            dailyTarget: c.decode(Double.self, forKey: .dailyTarget),
            restDaysPerWeek: c.decode(Int.self, forKey: .restDaysPerWeek),
            startDay: c.decode(LocalDay.self, forKey: .startDay),
            endDay: c.decode(LocalDay.self, forKey: .endDay),
            completedAt: c.decodeIfPresent(Date.self, forKey: .completedAt),
            endedAt: c.decodeIfPresent(Date.self, forKey: .endedAt),
            createdAt: c.decode(Date.self, forKey: .createdAt),
            // Stored and received commitments keep the rules they were made under; only new ones are screened by words.
            screensKeywords: false
        )
    }

    /// The token that lets ranking code run. Present only for a competitive commitment on a rankable metric.
    public var competitiveMetric: CompetitiveMetric? {
        mode == .competitive ? try? CompetitiveMetric(metric) : nil
    }

    /// Nothing is counted after this instant: the end day has finished in every time zone.
    public var closeInstant: Date {
        let natural = MemberCalendar.latestEndOfDay(endDay)
        return endedAt.map { min($0, natural) } ?? natural
    }

    public func status(now: Date) -> GroupCommitmentStatus {
        if completedAt != nil {
            return .completed
        }
        if endedAt != nil || now >= closeInstant {
            return .ended
        }
        // The earliest zone (UTC+14) has begun the start day 14 hours before UTC does.
        return now < MemberCalendar.startOfDay(startDay, timeZoneID: "Pacific/Kiritimati") ? .upcoming : .active
    }

    /// Whether this commitment still accepts changes and contributions.
    public func isOpen(now: Date) -> Bool {
        let state = status(now: now)
        return state == .active || state == .upcoming
    }
}

public enum ParticipationState: String, Sendable, Codable, CaseIterable, Hashable {
    case invited
    case joined
    case paused
    case left
    case removed
}

/// What a member shares about their own progress in one commitment. Chosen per commitment, by them.
public enum SharingDetail: String, Sendable, Codable, CaseIterable, Hashable {
    /// Others see whether they kept each day, never the amount.
    case completionOnly
    /// Others also see the amount they added.
    case amount

    public var title: String {
        switch self {
        case .completionOnly: "Done or not done"
        case .amount: "The amount too"
        }
    }
}

/// What a member chooses when they join or later change.
public struct ParticipationSettings: Sendable, Codable, Hashable {
    public var timeZoneID: String
    public var sharing: SharingDetail
    /// Agreement to be ranked. Meaningful only in a competitive commitment.
    public var competitiveConsent: Bool
    /// The member's own daily target. `nil` uses the commitment's.
    public var individualDailyTarget: Double?

    public init(
        timeZoneID: String,
        sharing: SharingDetail = .completionOnly,
        competitiveConsent: Bool = false,
        individualDailyTarget: Double? = nil
    ) {
        self.timeZoneID = timeZoneID
        self.sharing = sharing
        self.competitiveConsent = competitiveConsent
        self.individualDailyTarget = individualDailyTarget
    }
}

public struct CommitmentParticipation: Identifiable, Sendable, Codable, Hashable {
    public let commitmentID: GroupCommitmentID
    public let userID: UserID
    public var state: ParticipationState
    public var settings: ParticipationSettings
    public var joinedAt: Date
    /// The member's days off, set ahead of time.
    public var restDays: Set<LocalDay>
    /// Stretches the member paused. Days inside are not expected of them.
    public var pauses: [DaySpan]
    /// The last day expected of a member who left or was removed. Their earlier contributions stay in totals.
    public var exitDay: LocalDay?
    /// The member asked not to be shown by name once gone (or while in). Totals keep their contributions.
    public var hidesName: Bool
    /// The account was deleted. Nothing of theirs is shown or counted.
    public var accountDeleted: Bool

    public var id: String {
        "\(commitmentID)|\(userID)"
    }

    public var timeZoneID: String {
        settings.timeZoneID
    }

    public init(
        commitmentID: GroupCommitmentID,
        userID: UserID,
        state: ParticipationState,
        settings: ParticipationSettings,
        joinedAt: Date,
        restDays: Set<LocalDay> = [],
        pauses: [DaySpan] = [],
        exitDay: LocalDay? = nil,
        hidesName: Bool = false,
        accountDeleted: Bool = false
    ) {
        self.commitmentID = commitmentID
        self.userID = userID
        self.state = state
        self.settings = settings
        self.joinedAt = joinedAt
        self.restDays = restDays
        self.pauses = pauses
        self.exitDay = exitDay
        self.hidesName = hidesName
        self.accountDeleted = accountDeleted
    }

    /// Whether the member currently takes part (and so may contribute).
    public var isTakingPart: Bool {
        state == .joined
    }

    /// Whether their past contributions are part of what the group has done.
    public var hasCounted: Bool {
        state != .invited && !accountDeleted
    }

    public func today(now: Date) -> LocalDay {
        MemberCalendar.localDay(of: now, timeZoneID: timeZoneID)
    }
}

/// One member's derived summary for one of their days. Never a raw sample: a day's total in the
/// commitment's unit, or a done tick. The key makes sending it twice the same as sending it once.
public struct CommitmentContribution: Sendable, Codable, Hashable, Identifiable {
    public let commitmentID: GroupCommitmentID
    public let userID: UserID
    public let day: LocalDay
    /// The day's total in the commitment's unit. Zero for personal-only metrics, which carry a tick only.
    public let value: Double
    public let completed: Bool
    public let recordedAt: Date

    public static let maxValue = 10_000_000.0

    public init(commitmentID: GroupCommitmentID, userID: UserID, day: LocalDay, value: Double, completed: Bool, recordedAt: Date) {
        self.commitmentID = commitmentID
        self.userID = userID
        self.day = day
        self.value = value
        self.completed = completed
        self.recordedAt = recordedAt
    }

    /// One contribution per member per commitment per day; a later one for the same day replaces it.
    public var idempotencyKey: String {
        "\(commitmentID)|\(userID)|\(day.key)"
    }

    public var id: String {
        idempotencyKey
    }
}
