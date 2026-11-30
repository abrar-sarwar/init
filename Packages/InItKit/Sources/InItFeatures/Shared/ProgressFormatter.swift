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

    public static func cadence(_ cadence: GoalCadence) -> String {
        switch cadence {
        case .daily: "Today"
        case .weekly: "This week"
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
