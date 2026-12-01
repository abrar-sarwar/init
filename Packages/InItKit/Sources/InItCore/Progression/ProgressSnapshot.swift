import Foundation

/// The computed state of one goal at a moment in time. Produced by `ProgressionEngine`.
public struct ProgressSnapshot: Sendable, Hashable {
    public let goalID: GoalID
    /// The period the accumulated value applies to. `nil` end means open-ended.
    public let periodStart: Date
    public let periodEnd: Date?
    public let accumulatedValue: Double
    public let targetValue: Double
    /// `accumulatedValue / targetValue`, clamped to 0...1.
    public let completionFraction: Double
    /// Unclamped ratio, so "150% of target" can be celebrated.
    public let rawRatio: Double
    public let isComplete: Bool
    /// Consecutive periods (days or weeks) in which the target was met, counting backwards from
    /// the current period. `nil` for non-recurring goals, where a streak is meaningless.
    public let currentStreak: Int?
    /// How much of the accumulated value came from each evidence class. Informational only.
    public let evidenceBreakdown: [EvidenceClassification: Double]
    public let entryCount: Int

    public init(
        goalID: GoalID,
        periodStart: Date,
        periodEnd: Date?,
        accumulatedValue: Double,
        targetValue: Double,
        currentStreak: Int?,
        evidenceBreakdown: [EvidenceClassification: Double],
        entryCount: Int,
        isLimit: Bool = false
    ) {
        self.goalID = goalID
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.accumulatedValue = accumulatedValue
        self.targetValue = targetValue
        let ratio = targetValue > 0 ? accumulatedValue / targetValue : 0
        rawRatio = ratio
        completionFraction = min(max(ratio, 0), 1)
        // A ceiling is judged when its period ends (`CommitmentCalendar`); reaching it is not a win.
        isComplete = !isLimit && ratio >= 1
        self.currentStreak = currentStreak
        self.evidenceBreakdown = evidenceBreakdown
        self.entryCount = entryCount
    }
}

/// Aggregate view of many participants' snapshots, for circles and challenges.
public struct CollectiveSnapshot: Sendable, Hashable {
    public let participantCount: Int
    public let completedCount: Int
    public let averageCompletion: Double
    public let totalAccumulated: Double

    public init(participantCount: Int, completedCount: Int, averageCompletion: Double, totalAccumulated: Double) {
        self.participantCount = participantCount
        self.completedCount = completedCount
        self.averageCompletion = averageCompletion
        self.totalAccumulated = totalAccumulated
    }
}
