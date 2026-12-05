import Foundation

// Three things are kept apart on purpose:
//
//   1. Progress entries (`ProgressEntry`): what happened. Many per period are normal for a goal
//      that is measured, and they can be corrected or removed.
//   2. Completion records (`PeriodCompletion`, here): that a goal's target was reached in one
//      period. At most one per goal and period, written once and never rewritten.
//   3. Reward eligibility: what a completed period earns. It reads completion records and entries
//      and lives with the rewards (`InItCore/Rewards`), not here.
//
// Keeping 2 separate from 1 is what makes a correction safe: removing an entry and logging it
// again changes what the goal shows, and cannot produce a second completion for the same period.

/// The fact that a goal's target was reached in one period.
public struct PeriodCompletion: Sendable, Codable, Hashable, Identifiable {
    public let goalID: GoalID
    /// `CommitmentPeriod.key`: the period's calendar name in the goal's own time zone.
    public let periodKey: String
    /// When the target was reached, taken from the entry that reached it.
    public let completedAt: Date
    /// When this record was written.
    public let recordedAt: Date

    public init(goalID: GoalID, periodKey: String, completedAt: Date, recordedAt: Date) {
        self.goalID = goalID
        self.periodKey = periodKey
        self.completedAt = completedAt
        self.recordedAt = recordedAt
    }

    /// One record per goal and period: this is the uniqueness every store enforces.
    public var id: String {
        "\(goalID)|\(periodKey)"
    }
}

/// Completion records as one value, with the one rule for adding to them in one place so every
/// store behaves the same: a goal and period that is already recorded is left exactly as it was.
public struct CompletionBook: Sendable, Codable, Hashable {
    public var schemaVersion = 1
    /// Keyed by `PeriodCompletion.id`.
    public private(set) var records: [String: PeriodCompletion] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case records
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        records = try c.decodeIfPresent([String: PeriodCompletion].self, forKey: .records) ?? [:]
    }

    /// Adds the completions that are not recorded yet and returns those. The first record for a
    /// period wins: a later one, from another device or a retry, changes nothing.
    @discardableResult
    public mutating func record(_ completions: [PeriodCompletion]) -> [PeriodCompletion] {
        var added: [PeriodCompletion] = []
        for completion in completions where records[completion.id] == nil {
            records[completion.id] = completion
            added.append(completion)
        }
        return added
    }

    public func completion(goalID: GoalID, periodKey: String) -> PeriodCompletion? {
        records["\(goalID)|\(periodKey)"]
    }

    public func completions(for goalID: GoalID) -> [PeriodCompletion] {
        records.values.filter { $0.goalID == goalID }.sorted { ($0.completedAt, $0.periodKey) < ($1.completedAt, $1.periodKey) }
    }

    /// A goal that is deleted takes its records with it.
    public mutating func removeAll(for goalID: GoalID) {
        records = records.filter { $0.value.goalID != goalID }
    }
}

/// Where completion records are kept. On the device in development; with a backend the same
/// uniqueness is a primary key on (goal, period), so two devices completing the same day at the
/// same moment still leave one record.
public protocol CompletionRepository: Sendable {
    func completions(for goalID: GoalID) async -> [PeriodCompletion]
    /// Writes the records that are new and returns exactly those. Safe to call with records that
    /// were already written: they are ignored.
    @discardableResult
    func record(_ completions: [PeriodCompletion]) async -> [PeriodCompletion]
}

public enum CommitmentError: Error, Sendable, Hashable, LocalizedError {
    /// The yes/no commitment is already answered for this period.
    case alreadyComplete(next: Date?)
    /// A daily commitment on a day it isn't scheduled.
    case restDay(next: Date?)
    case notStarted(start: Date)
    case ended
    /// A goal that counts once per day already has today.
    case alreadyCountedToday(next: Date?)
    /// The goal is counted by an automatic source and takes no manual check-ins (`TrackingPolicy`).
    case trackedAutomatically

    public var errorDescription: String? {
        switch self {
        case .alreadyComplete: "That's already done for this period."
        case .alreadyCountedToday: "Today already counts for this goal."
        case .trackedAutomatically: "This goal is tracked automatically, so there's nothing to log by hand."
        case .restDay: "Today is a rest day for this goal."
        case .notStarted: "This goal hasn't started yet."
        case .ended: "This goal has ended."
        }
    }
}
