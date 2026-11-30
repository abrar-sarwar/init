import Foundation
import InItCore
import Observation

/// Manual check-in for one goal. Values are entered in the goal's natural unit and converted.
@MainActor
@Observable
public final class CheckInViewModel {
    public let goal: Goal
    public var count: Int = 1
    public var minutes: Int = 20
    public var quantityText = ""
    public var completed = true
    public var note = ""
    public var recordedAt = Date()
    public private(set) var errorMessage: String?
    public private(set) var isSaving = false
    private let repository: any GoalRepository

    public init(goal: Goal, dependencies: AppDependencies) {
        self.goal = goal
        repository = dependencies.goals
        if case .duration = goal.target.metric {
            minutes = max(5, Int((goal.target.value / 60).rounded()))
        }
    }

    /// The entry value in the metric's base unit (seconds for duration), or nil when invalid.
    public var value: Double? {
        switch goal.target.metric {
        case .count: return count > 0 ? Double(count) : nil
        case .duration: return minutes > 0 ? Double(minutes * 60) : nil
        case .quantity:
            let cleaned = quantityText.replacingOccurrences(of: ",", with: "")
            guard let v = Double(cleaned), v > 0 else { return nil }
            return v
        case .completion: return completed ? 1 : nil
        }
    }

    public var unitLabel: String {
        goal.target.metric.unitLabel
    }

    public func save() async -> ProgressEntry? {
        guard let value else {
            errorMessage = "Enter an amount greater than zero."
            return nil
        }
        isSaving = true
        defer { isSaving = false }
        let entry = ProgressEntry(
            goalID: goal.id,
            value: value,
            recordedAt: min(recordedAt, Date()),
            source: .manual,
            note: note.isEmpty ? nil : note
        )
        do {
            try await repository.record(entry)
            return entry
        } catch {
            errorMessage = "Couldn't save the check-in."
            return nil
        }
    }

    /// One-tap check-in used by Today for count and completion goals.
    /// - Parameter now: when the check-in happened. Callers pass their date provider's time so the
    ///   entry lands in the period the rest of the screen is showing.
    public static func quickEntry(for goal: Goal, now: Date = Date()) -> ProgressEntry? {
        switch goal.target.metric {
        case .count: ProgressEntry(goalID: goal.id, value: 1, recordedAt: now, source: .manual)
        case .completion: ProgressEntry(goalID: goal.id, value: 1, recordedAt: now, source: .manual)
        case .duration, .quantity: nil
        }
    }
}
