import Foundation

/// The result of folding events over one definition.
public struct AchievementEvaluation: Sendable, Hashable {
    /// Raw running value (not capped at the target).
    public let value: Int
    /// The time of the event that first took the value to the target. `nil` while still short.
    public let unlockedAt: Date?
}

/// Pure, deterministic rules engine. Given the same events it always gives the same answer, in any
/// delivery order: events are sorted by (time, key) before folding, so a late or out-of-order event
/// lands where it belongs and an unlock's time is the time of the event that crossed the threshold.
public enum AchievementEvaluator {
    /// Canonical order.
    public static func ordered(_ events: [AchievementEvent]) -> [AchievementEvent] {
        events.sorted { ($0.occurredAt, $0.idempotencyKey) < ($1.occurredAt, $1.idempotencyKey) }
    }

    /// Drops repeated keys (the first in canonical order wins; a grown health total wins over a smaller one).
    public static func unique(_ events: [AchievementEvent]) -> [AchievementEvent] {
        var byKey: [String: AchievementEvent] = [:]
        for event in ordered(events) {
            if let existing = byKey[event.idempotencyKey] {
                if existing.isSuperseded(by: event) { byKey[event.idempotencyKey] = event }
            } else {
                byKey[event.idempotencyKey] = event
            }
        }
        return ordered(Array(byKey.values))
    }

    /// `events` must already be unique and in canonical order (`AchievementLedger` keeps them so).
    public static func evaluate(_ definition: AchievementDefinition, events: [AchievementEvent]) -> AchievementEvaluation {
        var fold = Fold(rule: definition.rule)
        var unlockedAt: Date?
        for event in events {
            if let window = definition.window, !window.contains(event.occurredAt) { continue }
            guard fold.consume(event) else { continue }
            if unlockedAt == nil, fold.value >= definition.target {
                unlockedAt = event.occurredAt
            }
        }
        return AchievementEvaluation(value: fold.value, unlockedAt: unlockedAt)
    }

    /// Mutable per-rule state. `consume` returns whether the event was relevant to the rule.
    private struct Fold {
        let rule: AchievementRule
        private(set) var value = 0
        private var seen: Set<String> = []
        private var dayTotals: [String: Double] = [:]
        /// Per day, the distinct people counted so far.
        private var encouraged: [String: Set<String>] = [:]
        private var completionDays: [Int] = []
        private var completionDaySet: Set<Int> = []

        init(rule: AchievementRule) {
            self.rule = rule
        }

        mutating func consume(_ event: AchievementEvent) -> Bool {
            switch rule {
            case let .count(counter): return consumeCount(counter, event)
            case .streak:
                guard case let .consistencyMilestoneReached(_, streak, _) = event.payload else { return false }
                value = max(value, streak)
                return true
            case let .sum(sum): return consumeSum(sum, event)
            case let .encouragement(cap):
                guard case let .encouragementSent(target, day) = event.payload else { return false }
                var people = encouraged[day, default: []]
                // A second tap on the same person, or anyone past the daily cap, counts for nothing.
                if !people.contains(target), people.count < cap {
                    people.insert(target)
                    encouraged[day] = people
                    value += 1
                }
                return true
            case let .comeback(gap):
                guard case let .commitmentCompleted(_, _, day, _, scheduledDaily, _) = event.payload, scheduledDaily,
                      let ordinal = DayKey(rawValue: day).ordinal else { return false }
                if completionDaySet.insert(ordinal).inserted {
                    // Events arrive in time order, so the previous completion day is the last one seen.
                    if let previous = completionDays.last, ordinal - previous - 1 >= gap { value += 1 }
                    completionDays.append(ordinal)
                }
                return true
            case let .milo(kind):
                guard case let .miloMilestone(eventKind, count) = event.payload, eventKind == kind else { return false }
                value = max(value, count)
                return true
            }
        }

        private mutating func consumeCount(_ counter: AchievementCounter, _ event: AchievementEvent) -> Bool {
            let identity: String?
            switch (counter, event.payload) {
            case let (.goalsCreated, .commitmentCreated(goal)): identity = goal
            case let (.commitmentsCompleted, .commitmentCompleted(goal, period, _, _, _, _)): identity = "\(goal)|\(period)"
            case let (.circleCommitmentsCompleted, .commitmentCompleted(goal, period, _, circle, _, _)) where circle != nil:
                identity = "\(goal)|\(period)"
            case let (.circlesJoinedOrCreated, .circleJoined(circle, _)): identity = circle
            case let (.circlesJoinedOrCreated, .circleCreated(circle)): identity = circle
            case let (.circlesCreated, .circleCreated(circle)): identity = circle
            case let (.circlesAtCreation, .circleJoined(circle, atCreation)) where atCreation: identity = circle
            case let (.circlesAtCreation, .circleCreated(circle)): identity = circle
            case let (.challengesJoined, .challengeJoined(challenge)): identity = challenge
            case let (.challengesCompleted, .challengeCompleted(challenge, _)): identity = challenge
            case let (.collectiveChallengesCompleted, .challengeCompleted(challenge, collective)) where collective: identity = challenge
            case let (.challengeContributions, .challengeContributed(challenge)): identity = challenge
            case let (.journeysShared, .journeyShared(journey)): identity = journey
            case let (.focusSessions, .focusSessionCompleted(session, _, _)): identity = session
            case let (.activeDays, .commitmentProgressUpdated(_, day)): identity = day
            case let (.activeDays, .commitmentCompleted(_, _, day, _, _, _)): identity = day
            case let (.verifiedWorkoutDays, .workoutCompleted(day, verified)) where verified: identity = day
            case let (.earlyMorningDays, .commitmentCompleted(_, _, day, _, _, early)) where early: identity = day
            case let (.anyActivity, .commitmentCreated(goal)): identity = "c|\(goal)"
            case let (.anyActivity, .commitmentCompleted(goal, period, _, _, _, _)): identity = "d|\(goal)|\(period)"
            case let (.anyActivity, .commitmentProgressUpdated(goal, day)): identity = "p|\(goal)|\(day)"
            case let (.anyActivity, .focusSessionCompleted(session, _, _)): identity = "f|\(session)"
            default: identity = nil
            }
            guard let identity else { return false }
            if seen.insert(identity).inserted { value += 1 }
            return true
        }

        private mutating func consumeSum(_ sum: AchievementSum, _ event: AchievementEvent) -> Bool {
            switch (sum, event.payload) {
            case let (.focusMinutes, .focusSessionCompleted(session, minutes, _)):
                if seen.insert(session).inserted { value += max(0, minutes) }
                return true
            case let (_, .healthDayTotal(metric, day, amount)) where metric.sum == sum:
                // A day counts once, at its highest total, so a growing step count never double counts.
                let key = day
                let new = max(dayTotals[key] ?? 0, max(0, amount))
                dayTotals[key] = new
                value = Int(dayTotals.values.reduce(0, +).rounded(.down))
                return true
            default:
                return false
            }
        }
    }
}

extension DayKey {
    /// Days since 1970-01-01 for a valid key, with no calendar involved (proleptic Gregorian).
    /// Two keys' difference is the number of days between them whatever the time zone.
    var ordinal: Int? {
        guard isValid else { return nil }
        let parts = rawValue.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var year = parts[0]
        let month = parts[1], day = parts[2]
        if month <= 2 { year -= 1 }
        let era = (year >= 0 ? year : year - 399) / 400
        let yearOfEra = year - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }
}
