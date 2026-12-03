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
    /// True after a save that completed the period. Each period completes once, so this is what
    /// tells the screen behind the sheet to celebrate.
    public private(set) var completedPeriod = false
    /// A goal that counts days already has the chosen day.
    public private(set) var dayAlreadyCounted = false
    /// Where the commitment stands for the day chosen in the sheet. `nil` until loaded.
    public private(set) var status: CommitmentStatus?
    private let dependencies: AppDependencies

    /// - Parameter date: the day being logged. An earlier day is a correction to the history.
    public init(goal: Goal, dependencies: AppDependencies, date: Date? = nil) {
        self.goal = goal
        self.dependencies = dependencies
        recordedAt = min(date ?? dependencies.dateProvider.now(), dependencies.dateProvider.now())
        if case .duration = goal.target.metric {
            minutes = max(5, Int((goal.target.value / 60).rounded()))
        }
    }

    private var service: CommitmentService {
        CommitmentService(dependencies: dependencies)
    }

    public var isBinary: Bool {
        goal.target.metric == .completion
    }

    /// How this goal may be checked in, from the one policy every screen uses.
    public var policy: TrackingPolicy {
        TrackingPolicy(for: goal)
    }

    /// The period the chosen day falls in.
    public var goalPeriod: CommitmentPeriod {
        status?.period ?? service.calendar.period(for: goal, containing: recordedAt)
    }

    /// One tap is all the sheet asks for: a yes/no goal, or a goal that counts days.
    public var isSingleTap: Bool {
        policy.input == .tap
    }

    /// A yes/no commitment that can't be answered for the chosen day, and why. `nil` when it can.
    public var lockedReason: String? {
        if !policy.allowsManualCheckIn {
            return CommitmentError.trackedAutomatically.errorDescription
        }
        if dayAlreadyCounted {
            return "This day already counts toward \(CommitmentFormatter.periodWord(goalPeriod))'s goal."
        }
        guard isBinary, let status, !status.acceptsCompletion else { return nil }
        let calendar = service.calendar.ownCalendar(for: goal)
        let next = CommitmentFormatter.next(status, now: dependencies.dateProvider.now(), calendar: calendar)
        let headline = CommitmentFormatter.headline(status) ?? "Nothing to check off"
        return [headline + ".", next.map { $0 + "." }].compactMap(\.self).joined(separator: " ")
    }

    /// Reads where the commitment stands for the chosen day. Call when the sheet opens and when
    /// the day changes.
    public func refreshStatus() async {
        let entries = await (try? dependencies.goals.entries(for: goal.id)) ?? []
        status = service.status(for: goal, entries: entries, on: recordedAt)
        dayAlreadyCounted = service.calendar.dayAlreadyCounted(on: recordedAt, for: goal, existing: entries)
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
        // A second tap while the first is saving is the same check-in, not another one.
        guard !isSaving else { return nil }
        guard policy.allowsManualCheckIn else {
            errorMessage = CommitmentError.trackedAutomatically.errorDescription
            return nil
        }
        guard let value = isSingleTap ? 1 : value else {
            errorMessage = "Enter an amount greater than zero."
            return nil
        }
        isSaving = true
        defer { isSaving = false }
        completedPeriod = false
        let entry = ProgressEntry(
            goalID: goal.id,
            value: value,
            recordedAt: min(recordedAt, dependencies.dateProvider.now()),
            source: .manual,
            note: note.isEmpty ? nil : note
        )
        do {
            // A yes/no goal comes back as the period's one check-off; a period that is already
            // answered is refused rather than answered again.
            let logged = try await service.log(entry, for: goal)
            completedPeriod = logged.completedAPeriod
            await refreshStatus()
            return logged.entry
        } catch let error as CommitmentError {
            await refreshStatus()
            errorMessage = lockedReason ?? error.errorDescription
            return nil
        } catch {
            errorMessage = "Couldn't save the check-in."
            return nil
        }
    }

    /// One-tap check-in used by Today for count and completion goals.
    ///
    /// For a yes/no goal this is the period's one check-off: its identifier comes from the goal and
    /// the period, so tapping again, retrying or tapping on another device yields this same entry.
    /// - Parameters:
    ///   - now: when the check-in happened. Callers pass their date provider's time so the entry
    ///     lands in the period the rest of the screen is showing.
    ///   - calendar: the calendar periods are counted in.
    public static func quickEntry(
        for goal: Goal,
        now: Date = Date(),
        calendar: CommitmentCalendar = CommitmentCalendar()
    ) -> ProgressEntry? {
        switch goal.target.metric {
        case .count: ProgressEntry(goalID: goal.id, value: 1, recordedAt: now, source: .manual)
        case .completion: calendar.checkOff(for: goal, at: now)
        case .duration, .quantity: nil
        }
    }
}
