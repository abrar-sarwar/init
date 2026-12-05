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
    /// When the target (amount, unit or cadence) last changed. Periods that ended before it are not
    /// completed after the fact: lowering 10,000 steps to 5,000 doesn't complete last week's days, earn
    /// their rewards or celebrate them. `nil` for goals whose target never changed.
    public var targetSince: Date?
    /// The journey this goal was started from (for example from a reel). `nil` for goals made from scratch.
    public var journeyID: UUID?
    /// The broader goal this commitment works toward ("Walk 6,000 steps" toward "Lose weight"). Only a link to show the
    /// relationship: it never changes how either goal is counted. `nil` for a goal that stands on its own.
    public var objectiveID: GoalID?
    /// Which days the commitment is on, when it ends, its reminders and its time zone.
    /// `nil` means every day, ongoing, in the device's time zone. See `GoalSchedule`.
    public var schedule: GoalSchedule?
    /// Set for goals made through a specialized health setup. `nil` for every other goal.
    public var healthKind: HealthGoalKind?
    public let createdAt: Date
    public var startDate: Date
    public var isArchived: Bool
    /// Circles this goal's progress is visible to. Empty for private goals.
    public var sharedWith: [CircleID]
    /// The person's explicit consent to count this commitment's progress in groups (challenges,
    /// shared totals, boards) when it is filled in automatically. Off until they turn it on. See `SharingPolicy`.
    public var sharesProgress: Bool
    /// Whether others may find this commitment through goal matching. Nothing is published until `.allowed`.
    public var matchingConsent: MatchingConsent

    /// - Parameter visibility: pass `nil` to apply the product default for the category
    ///   (sensitive categories are always private by default).
    public init(
        id: GoalID = GoalID(),
        ownerID: UserID,
        title: String,
        detail: String? = nil,
        category: GoalCategory,
        target: GoalTarget,
        visibility: GoalVisibility? = nil,
        tracking: TrackingPreference = .manual,
        trackingSource: TrackingSourceID? = nil,
        journeyID: UUID? = nil,
        objectiveID: GoalID? = nil,
        healthKind: HealthGoalKind? = nil,
        createdAt: Date = Date(),
        startDate: Date? = nil,
        isArchived: Bool = false,
        sharedWith: [CircleID] = [],
        schedule: GoalSchedule? = nil,
        sharesProgress: Bool = false,
        matchingConsent: MatchingConsent = .unset
    ) {
        self.id = id
        self.ownerID = ownerID
        self.title = title
        self.detail = detail
        self.category = category
        self.target = target
        self.visibility = visibility ?? GoalVisibility.default(for: category)
        self.tracking = tracking
        self.trackingSource = trackingSource
        self.journeyID = journeyID
        self.objectiveID = objectiveID
        self.healthKind = healthKind
        self.createdAt = createdAt
        self.startDate = startDate ?? createdAt
        self.isArchived = isArchived
        self.sharedWith = sharedWith
        self.schedule = schedule
        self.sharesProgress = sharesProgress
        self.matchingConsent = matchingConsent
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case ownerID
        case title
        case detail
        case category
        case target
        case visibility
        case tracking
        case trackingSource
        case trackingSince
        case targetSince
        case journeyID
        case objectiveID
        case schedule
        case healthKind
        case createdAt
        case startDate
        case isArchived
        case sharedWith
        case sharesProgress
        case matchingConsent
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(GoalID.self, forKey: .id)
        ownerID = try c.decode(UserID.self, forKey: .ownerID)
        title = try c.decode(String.self, forKey: .title)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        category = try c.decode(GoalCategory.self, forKey: .category)
        target = try c.decode(GoalTarget.self, forKey: .target)
        visibility = try c.decode(GoalVisibility.self, forKey: .visibility)
        tracking = try c.decode(TrackingPreference.self, forKey: .tracking)
        trackingSource = try c.decodeIfPresent(TrackingSourceID.self, forKey: .trackingSource)
        trackingSince = try c.decodeIfPresent(Date.self, forKey: .trackingSince)
        targetSince = try c.decodeIfPresent(Date.self, forKey: .targetSince)
        journeyID = try c.decodeIfPresent(UUID.self, forKey: .journeyID)
        objectiveID = try c.decodeIfPresent(GoalID.self, forKey: .objectiveID)
        schedule = try c.decodeIfPresent(GoalSchedule.self, forKey: .schedule)
        // A kind this build doesn't know (written by a newer one) reads as an ordinary goal.
        healthKind = (try? c.decodeIfPresent(String.self, forKey: .healthKind)).flatMap { $0 }.flatMap(HealthGoalKind.init(rawValue:))
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        startDate = try c.decode(Date.self, forKey: .startDate)
        isArchived = try c.decode(Bool.self, forKey: .isArchived)
        sharedWith = try c.decodeIfPresent([CircleID].self, forKey: .sharedWith) ?? []
        sharesProgress = try c.decodeIfPresent(Bool.self, forKey: .sharesProgress) ?? false
        matchingConsent = (try? c.decodeIfPresent(MatchingConsent.self, forKey: .matchingConsent)).flatMap { $0 } ?? .unset
    }
}
