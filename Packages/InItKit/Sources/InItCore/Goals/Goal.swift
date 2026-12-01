import Foundation

public typealias GoalID = Identifier<Goal>

/// A personal ambition the user is pursuing. Pure value type: no UI, storage or network concerns.
public struct Goal: Identifiable, Sendable, Codable, Hashable {
    public let id: GoalID
    public let ownerID: UserID
    public var title: String
    public var detail: String?
    public var category: GoalCategory
    public var target: GoalTarget
    public var visibility: GoalVisibility
    public var tracking: TrackingPreference
    /// Which automatic source feeds this goal when `tracking` is automatic. `nil` = none chosen.
    public var trackingSource: TrackingSourceID?
    /// When the current `trackingSource` was chosen. Observations that ended before this are not
    /// imported, so switching source can't count the same activity a second time.
    public var trackingSince: Date?
    /// The journey this goal was started from (for example from a reel). `nil` for goals made from scratch.
    public var journeyID: UUID?
    /// Which days the commitment is on, when it ends, its reminders and its time zone.
    /// `nil` means every day, ongoing, in the device's time zone. See `GoalSchedule`.
    public var schedule: GoalSchedule?
    /// Set for goals made through a specialized health setup. `nil` for every other goal.
    public var healthKind: HealthGoalKind?
