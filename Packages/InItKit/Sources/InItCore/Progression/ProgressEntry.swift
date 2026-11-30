import Foundation

public typealias ProgressEntryID = Identifier<ProgressEntry>

/// A single unit of progress toward a goal: a check-in, a synced workout, a logged amount.
public struct ProgressEntry: Identifiable, Sendable, Codable, Hashable {
    public let id: ProgressEntryID
    public let goalID: GoalID
    /// Amount in the goal metric's base unit (seconds for duration, count for count, 1 for completion).
    public var value: Double
    public var recordedAt: Date
    public var source: ProgressSource
    public var evidence: EvidenceClassification
    public var note: String?

    /// HealthKit observations are personal. Sharing a goal does not share its Health data.
    public var isShareable: Bool {
        source != .healthKit
    }

    public init(
        id: ProgressEntryID = ProgressEntryID(),
        goalID: GoalID,
        value: Double,
        recordedAt: Date = Date(),
        source: ProgressSource = .manual,
        evidence: EvidenceClassification? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.goalID = goalID
        self.value = value
        self.recordedAt = recordedAt
        self.source = source
        self.evidence = evidence ?? source.defaultEvidence
        self.note = note
    }
}
