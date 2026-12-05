import Foundation

/// How progress on one goal is allowed to arrive, decided in one place.
///
/// Every screen that offers a check-in asks this instead of looking at the goal's metric on its own:
/// the row on Today, the "Check in" menu, the check-in sheet and the goal's page. So a step goal
/// counted by Apple Health never shows a "+" anywhere, and a reading goal always does.
///
/// The rules:
/// - A goal fed by a measured automatic source (steps, distance, sleep, energy, minutes) takes no
///   manual input. Typing steps in next to Apple Health's count would count the same walk twice. To
///   log by hand, the person switches the goal to manual tracking in its editor.
/// - A goal fed by an occasion source (workouts, gym visits) keeps an intentional manual fallback:
///   a workout without a watch still happened. The fallback is a single tap, at most once a day.
/// - A goal fed by the focus timer is logged by running the timer.
/// - A manual goal takes the input its metric needs.
///
/// Changes to these rules go through `docs/adr/0031-tracking-policy.md`.
public struct TrackingPolicy: Sendable, Hashable {
    public enum Input: String, Sendable, Hashable {
        /// Nothing to enter: progress arrives by itself.
        case none
        /// One tap: a yes/no check-off, or one more occasion.
        case tap
        /// A number in the goal's unit.
        case amount
        /// Minutes.
        case duration
        /// Run the focus timer.
        case timer
    }

    /// An automatic source is chosen for the goal.
    public let isAutomatic: Bool
    /// The person may record progress by hand.
    public let allowsManualCheckIn: Bool
    /// The manual check-in exists only as a fallback next to an automatic source.
    public let isFallback: Bool
    /// What the person enters when they check in.
    public let input: Input
    /// A day counts at most once toward the period (`GoalTarget.countsOncePerDay`, or a yes/no goal).
    public let countsOncePerDay: Bool
    /// The automatic source, when there is one.
    public let source: TrackingSourceID?

    public init(for goal: Goal) {
        let source = goal.tracking == .automaticWhenAuthorized ? goal.trackingSource : nil
        let metric = goal.target.metric
        let oncePerDay = goal.target.countsOncePerDay
        self.source = source
        isAutomatic = source != nil
        countsOncePerDay = oncePerDay || metric == .completion

        let manualInput: Input = switch metric {
        case .completion: .tap
        case .count: oncePerDay ? .tap : .amount
        case .duration: .duration
        case .quantity: .amount
        }

        guard let source else {
            allowsManualCheckIn = true
            isFallback = false
            input = manualInput
            return
        }
        if source == .focusTimer {
            // Time is logged by running the timer; a session forgotten to be started can still be
            // added as minutes from the sheet.
            allowsManualCheckIn = true
            isFallback = true
            input = .timer
        } else if Self.occasionSources.contains(source), metric == .completion || metric.isCount {
            allowsManualCheckIn = true
            isFallback = true
            input = .tap
        } else {
            allowsManualCheckIn = false
            isFallback = false
            input = .none
        }
    }

    /// Sources that count occasions (a workout, a visit) rather than measure an amount.
    public static let occasionSources: Set<TrackingSourceID> = [.healthWorkouts, .gymAttendance]

    /// Whether the goal is waiting on the person right now: they can check in, the period is open
    /// and it isn't a day off. Automatic goals with a fallback are not "waiting": they are being
    /// tracked, and the fallback lives on the goal's page.
    public func needsAction(_ status: CommitmentStatus?) -> Bool {
        guard allowsManualCheckIn, !isAutomatic else { return false }
        guard let status else { return true }
        switch status.state {
        case .open, .partial: return true
        case .complete, .restDay, .notStarted, .ended: return false
        }
    }
}

extension GoalMetric {
    var isCount: Bool {
        if case .count = self {
            return true
        }
        return false
    }
}
