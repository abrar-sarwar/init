import Foundation
import InItCore

/// Turns raw metric values into human text. Localisation arrives with a later phase.
public enum ProgressFormatter {
    public static func summary(_ snapshot: ProgressSnapshot, metric: GoalMetric) -> String {
        switch metric {
        case .completion:
            return snapshot.isComplete ? "Done" : "Not yet"
        case .duration:
            let done = Int((snapshot.accumulatedValue / 60).rounded())
            let target = Int((snapshot.targetValue / 60).rounded())
            return "\(done) / \(target) min"
        case let .count(unitLabel), let .quantity(unitLabel):
            return "\(number(snapshot.accumulatedValue)) / \(number(snapshot.targetValue)) \(unitLabel)"
        }
    }

    /// "3 runs every week", "20 min every day", "1,200 dollars by Apr 2".
    public static func target(_ goal: Goal) -> String {
        let amount: String = switch goal.target.metric {
        case .completion: "Done"
        case .duration: "\(Int((goal.target.value / 60).rounded())) min"
        case let .count(unit), let .quantity(unit): "\(number(goal.target.value)) \(unit)"
        }
        let when: String = switch goal.target.cadence {
        case .daily: "every day"
        case .weekly: "every week"
        case .monthly: "every month"
        case let .total(deadline?): "by \(deadline.formatted(date: .abbreviated, time: .omitted))"
        case .total(nil): "in total"
        }
        return "\(amount) \(when)"
    }

    /// "Every day", "Every week", "One-time target": how often, as opposed to the current period.
    public static func rhythm(_ cadence: GoalCadence) -> String {
        switch cadence {
        case .daily: "Every day"
        case .weekly: "Every week"
        case .monthly: "Every month"
        case .total: "One-time target"
        }
    }

    public static func cadence(_ cadence: GoalCadence) -> String {
        switch cadence {
        case .daily: "Today"
        case .weekly: "This week"
        case .monthly: "This month"
        case let .total(deadline?): "By \(deadline.formatted(date: .abbreviated, time: .omitted))"
        case .total(nil): "Overall"
        }
    }

    public static func streak(_ streak: Int?) -> String? {
        guard let streak, streak > 0 else { return nil }
        return "\(streak) in a row"
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0 ... 1)))
    }
}
