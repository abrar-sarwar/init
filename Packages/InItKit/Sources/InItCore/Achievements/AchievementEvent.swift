import Foundation

public enum HealthTotalMetric: String, Sendable, Codable, Hashable, CaseIterable {
    case steps
    case distanceMeters
    case flightsClimbed
    case mindfulMinutes

    var sum: AchievementSum {
        switch self {
        case .steps: .steps
        case .distanceMeters: .distanceMeters
        case .flightsClimbed: .flightsClimbed
        case .mindfulMinutes: .mindfulMinutes
        }
    }
}

/// One normalized fact the achievement engine can fold. Events carry ids and day keys, never goal
/// titles, notes, locations or media. Health totals stay in the on-device ledger.
///
/// Every event has an idempotency key that is stable for the real-world thing it describes, so the
/// same fact delivered twice (a retry, a replay, two devices) is one fact.
public struct AchievementEvent: Sendable, Codable, Hashable, Identifiable {
    public enum Payload: Sendable, Codable, Hashable {
        case commitmentCreated(goalID: String)
        case commitmentCompleted(
            goalID: String,
            periodKey: String,
            dayKey: String,
            circleID: String?,
            scheduledDaily: Bool,
            beforeNineAM: Bool
        )
        case commitmentProgressUpdated(goalID: String, dayKey: String)
        case circleJoined(circleID: String, atCreation: Bool)
        case circleCreated(circleID: String)
        case challengeJoined(challengeID: String)
        case challengeContributed(challengeID: String)
        case challengeCompleted(challengeID: String, collective: Bool)
        case journeyShared(journeyID: String)
        case focusSessionCompleted(sessionID: String, minutes: Int, dayKey: String)
        /// What a finished focus session adds for rewards: its area, who was there, whether the whole circle was. Local only;
        /// ids are the people's account ids and never leave the device (only unlocks are synced).
        case focusSessionDetail(sessionID: String, minutes: Int, dayKey: String, domain: String, partners: [String], wholeCircle: Bool)
        case consistencyMilestoneReached(goalID: String, streakDays: Int, dayKey: String)
        case workoutCompleted(dayKey: String, verified: Bool)
        case healthDayTotal(metric: HealthTotalMetric, dayKey: String, value: Double)
        case encouragementSent(targetID: String, dayKey: String)
        case miloMilestone(kind: MiloMilestoneKind, value: Int)
        case achievementUnlocked(achievementID: String)
    }

    public let idempotencyKey: String
    public let occurredAt: Date
    public let payload: Payload

    public var id: String {
        idempotencyKey
    }

    public init(idempotencyKey: String, occurredAt: Date, payload: Payload) {
        self.idempotencyKey = idempotencyKey
        self.occurredAt = occurredAt
        self.payload = payload
    }

    /// Whether the server may receive this event. Health-derived facts never leave the device.
    public var isServerShareable: Bool {
        switch payload {
        case .circleJoined, .circleCreated, .challengeCompleted: true
        case .commitmentCreated, .commitmentCompleted, .commitmentProgressUpdated, .challengeJoined, .challengeContributed,
             .journeyShared, .focusSessionCompleted, .focusSessionDetail, .consistencyMilestoneReached, .workoutCompleted, .healthDayTotal,
             .encouragementSent, .miloMilestone, .achievementUnlocked: false
        }
    }

    /// Whether a later delivery with the same key should replace this one. Only a daily health
    /// total that grew does: steps keep accumulating through the day. Same value twice changes nothing.
    func isSuperseded(by other: AchievementEvent) -> Bool {
        guard idempotencyKey == other.idempotencyKey,
              case let .healthDayTotal(_, _, old) = payload, case let .healthDayTotal(_, _, new) = other.payload else { return false }
        return new > old
    }
}

// MARK: Factories (one place for every key)

public extension AchievementEvent {
    static func commitmentCreated(goalID: GoalID, at date: Date) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "commitment-created:\(goalID)", occurredAt: date,
            payload: .commitmentCreated(goalID: goalID.description)
        )
    }

    static func commitmentCompleted(
        goalID: GoalID, periodKey: String, at date: Date, dayKey: DayKey, circleID: CircleID? = nil,
        scheduledDaily: Bool, beforeNineAM: Bool
    ) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "commitment-completed:\(goalID):\(periodKey)", occurredAt: date,
            payload: .commitmentCompleted(
                goalID: goalID.description, periodKey: periodKey, dayKey: dayKey.rawValue, circleID: circleID?.description,
                scheduledDaily: scheduledDaily, beforeNineAM: beforeNineAM
            )
        )
    }

    static func progressUpdated(goalID: GoalID, at date: Date, dayKey: DayKey) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "progress:\(goalID):\(dayKey)", occurredAt: date,
            payload: .commitmentProgressUpdated(goalID: goalID.description, dayKey: dayKey.rawValue)
        )
    }

    static func circleJoined(circleID: CircleID, at date: Date, atCreation: Bool) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "circle-joined:\(circleID)", occurredAt: date,
            payload: .circleJoined(circleID: circleID.description, atCreation: atCreation)
        )
    }

    static func circleCreated(circleID: CircleID, at date: Date) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "circle-created:\(circleID)", occurredAt: date,
            payload: .circleCreated(circleID: circleID.description)
        )
    }

    static func challengeJoined(challengeID: String, at date: Date) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "challenge-joined:\(challengeID)",
            occurredAt: date,
            payload: .challengeJoined(challengeID: challengeID)
        )
    }

    static func challengeContributed(challengeID: String, at date: Date) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "challenge-contributed:\(challengeID)", occurredAt: date,
            payload: .challengeContributed(challengeID: challengeID)
        )
    }

    static func challengeCompleted(challengeID: String, collective: Bool, at date: Date) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "challenge-completed:\(challengeID)", occurredAt: date,
            payload: .challengeCompleted(challengeID: challengeID, collective: collective)
        )
    }

    static func journeyShared(journeyID: String, at date: Date) -> AchievementEvent {
        AchievementEvent(idempotencyKey: "journey-shared:\(journeyID)", occurredAt: date, payload: .journeyShared(journeyID: journeyID))
    }

    static func focusSessionCompleted(sessionID: String, minutes: Int, at date: Date, dayKey: DayKey) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "focus:\(sessionID)", occurredAt: date,
            payload: .focusSessionCompleted(sessionID: sessionID, minutes: minutes, dayKey: dayKey.rawValue)
        )
    }

    static func focusSessionDetail(
        sessionID: String, minutes: Int, at date: Date, dayKey: DayKey, domain: ActivityDomain, partners: [UserID], wholeCircle: Bool
    ) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "focus-detail:\(sessionID)", occurredAt: date,
            payload: .focusSessionDetail(
                sessionID: sessionID, minutes: minutes, dayKey: dayKey.rawValue, domain: domain.rawValue,
                partners: partners.map(\.description).sorted(), wholeCircle: wholeCircle
            )
        )
    }

    static func consistencyMilestone(goalID: GoalID, streakDays: Int, at date: Date, dayKey: DayKey) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "streak:\(goalID):\(dayKey)", occurredAt: date,
            payload: .consistencyMilestoneReached(goalID: goalID.description, streakDays: streakDays, dayKey: dayKey.rawValue)
        )
    }

    /// One verified workout counts once per calendar day, however many sources saw it.
    static func workoutCompleted(dayKey: DayKey, verified: Bool, at date: Date) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "workout:\(dayKey):\(verified ? "v" : "u")", occurredAt: date,
            payload: .workoutCompleted(dayKey: dayKey.rawValue, verified: verified)
        )
    }

    static func healthDayTotal(_ metric: HealthTotalMetric, dayKey: DayKey, value: Double, at date: Date) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "health:\(metric.rawValue):\(dayKey)", occurredAt: date,
            payload: .healthDayTotal(metric: metric, dayKey: dayKey.rawValue, value: value)
        )
    }

    /// `tapID` makes each tap a distinct event; the evaluator still counts a person once per day.
    static func encouragementSent(to targetID: String, tapID: String, at date: Date, dayKey: DayKey) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "encouragement:\(dayKey):\(targetID):\(tapID)", occurredAt: date,
            payload: .encouragementSent(targetID: targetID, dayKey: dayKey.rawValue)
        )
    }

    static func miloMilestone(_ kind: MiloMilestoneKind, value: Int, at date: Date) -> AchievementEvent {
        AchievementEvent(
            idempotencyKey: "milo:\(kind.rawValue):\(value)", occurredAt: date,
            payload: .miloMilestone(kind: kind, value: value)
        )
    }
}
