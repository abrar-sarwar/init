import Foundation

/// A change to a commitment that the person's own history suggests. A proposal only: nothing
/// changes until the person confirms it, and then through the normal goal save.
public struct AccountabilityAdjustment: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        /// Most recent periods fell short of the target but something was done: make it achievable.
        case lowerTarget = "lower_target"
        /// Every recent period comfortably beat the target: offer a step up.
        case raiseTarget = "raise_target"
        /// Recent periods were empty after earlier activity: restart small, without judgement.
        case restart
    }

    public let goalID: GoalID
    public let kind: Kind
    /// The current target and the suggested one, in the metric's base unit (seconds for duration).
    public let from: Double
    public let to: Double
    /// How many finished periods were looked at, and how many met the target.
    public let periodsLooked: Int
    public let periodsMet: Int
    /// The middle amount reached in those periods.
    public let typical: Double

    public init(goalID: GoalID, kind: Kind, from: Double, to: Double, periodsLooked: Int, periodsMet: Int, typical: Double) {
        self.goalID = goalID
        self.kind = kind
        self.from = from
        self.to = to
        self.periodsLooked = periodsLooked
        self.periodsMet = periodsMet
        self.typical = typical
    }

    public var id: String {
        "\(goalID.description)-\(kind.rawValue)-\(to)"
    }

    /// Whether this adjustment changes the goal when applied (a restart only suggests a smaller first step).
    public var changesTarget: Bool {
        kind != .restart && to != from
    }

    /// The goal with the suggested target. Only called after the person confirms. Only the number changes: how the
    /// goal is counted stays as it was, and earlier periods keep the target they had (`targetSince`, as the goal editor).
    public func applied(to goal: Goal, now: Date = Date()) -> Goal? {
        guard goal.id == goalID, changesTarget, to > 0, goal.target.value == from else { return nil }
        var updated = goal
        updated.target = goal.target.changingValue(to: to)
        updated.targetSince = now
        return updated
    }
}

public extension GoalTarget {
    /// The same commitment with a different number. Metric, cadence, bound and whether it counts once per day are kept,
    /// so a change Milo offers can never silently change how a commitment is tracked.
    func changingValue(to value: Double) -> GoalTarget {
        GoalTarget(metric: metric, value: value, cadence: cadence, bound: bound, countsOncePerDay: countsOncePerDay)
    }

    /// True when `other` differs from this target in its number at most.
    func differsOnlyInValue(from other: GoalTarget) -> Bool {
        self == other.changingValue(to: value)
    }
}

/// Reads a commitment's finished periods and decides, with fixed rules, whether a different target
/// would serve the person better. All numbers come from `CommitmentCalendar`; an AI may phrase the
/// result but never computes it. See docs/ai/architecture.md ("Adaptive accountability").
public enum AdaptiveAccountability {
    /// Finished periods considered, most recent first.
    public static let window = 4

    public static func analyze(
        goal: Goal,
        entries: [ProgressEntry],
        calendar: CommitmentCalendar,
        now: Date
    ) -> AccountabilityAdjustment? {
        guard goal.target.cadence.isRecurring, !goal.isArchived, goal.target.bound == .atLeast else { return nil }
        let lookback: TimeInterval = switch goal.target.cadence {
        case .daily: 10 * 86_400
        case .weekly: 7 * 7 * 86_400
        default: 6 * 31 * 86_400
        }
        // A goal can start in the future; DateInterval traps when its end is before its start.
        let start = max(goal.startDate, now.addingTimeInterval(-lookback))
        guard start < now else { return nil }
        let interval = DateInterval(start: start, end: now)
        let finished = calendar.periods(for: goal, entries: entries, in: interval, asOf: now)
            .filter { $0.state == .completed || $0.state == .partial || $0.state == .missed }
            .filter { ($0.period.end ?? .distantFuture) <= now }
            .suffix(window)
        guard finished.count >= 3 else { return nil }
        let amounts = finished.map(\.accumulated)
        let met = finished.count { $0.state == .completed }
        let typical = median(amounts)
        let target = goal.target.value
        let recentTwo = amounts.suffix(2)

        func make(_ kind: AccountabilityAdjustment.Kind, to: Double) -> AccountabilityAdjustment {
            AccountabilityAdjustment(
                goalID: goal.id, kind: kind, from: target, to: to, periodsLooked: finished.count, periodsMet: met, typical: typical
            )
        }

        if recentTwo.allSatisfy({ $0 == 0 }), amounts.contains(where: { $0 > 0 }) {
            return make(.restart, to: target)
        }
        switch goal.target.metric {
        case .completion:
            return nil
        case .count, .duration, .quantity:
            if met <= 1, typical > 0, typical < target {
                let suggested = step(up: typical, metric: goal.target.metric)
                guard suggested < target else { return nil }
                return make(.lowerTarget, to: suggested)
            }
            if met == finished.count, typical >= target * 1.25 {
                let suggested = step(up: target, metric: goal.target.metric)
                return suggested > target ? make(.raiseTarget, to: suggested) : nil
            }
            return nil
        }
    }

    /// One manageable step above `amount`: +1 for counts, +5 minutes for time, +10% for quantities.
    static func step(up amount: Double, metric: GoalMetric) -> Double {
        switch metric {
        case .count: amount.rounded(.down) + 1
        case .duration: ((amount / 300).rounded(.down) + 1) * 300
        case .quantity: ((amount * 1.1) * 10).rounded() / 10
        case .completion: 1
        }
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    /// Milo's deterministic wording for an adjustment, used when no AI is involved and as the
    /// ground truth an AI phrasing must agree with.
    public static func message(for adjustment: AccountabilityAdjustment, goal: Goal) -> String {
        let unit = goal.target.metric.unitLabel
        let periodWord = switch goal.target.cadence {
        case .daily: "days"
        case .weekly: "weeks"
        case .monthly: "months"
        case .total: "periods"
        }
        func amount(_ value: Double) -> String {
            switch goal.target.metric {
            case .duration: "\(Int((value / 60).rounded())) minutes"
            case .count: "\(Int(value.rounded())) \(Int(value.rounded()) == 1 ? singular(unit) : unit)"
            default: "\(value.formatted(.number.precision(.fractionLength(0 ... 1)))) \(unit)"
            }
        }
        switch adjustment.kind {
        case .lowerTarget:
            return "You've been managing about \(amount(adjustment.typical)) most \(periodWord). Want to make \(amount(adjustment.to)) your target for \(goal.title) and build from there?"
        case .raiseTarget:
            return "You've beaten your target for \(goal.title) \(adjustment.periodsMet) \(periodWord) running. Want to try \(amount(adjustment.to)) next?"
        case .restart:
            return "\(goal.title) has been quiet for a bit, and that's okay. Want to restart with something small today?"
        }
    }

    private static func singular(_ unit: String) -> String {
        unit.hasSuffix("s") ? String(unit.dropLast()) : unit
    }
}
