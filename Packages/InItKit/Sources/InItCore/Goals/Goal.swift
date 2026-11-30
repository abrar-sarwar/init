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
    public let createdAt: Date
    public var startDate: Date
    public var isArchived: Bool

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
        createdAt: Date = Date(),
        startDate: Date? = nil,
        isArchived: Bool = false
    ) {
        self.id = id
        self.ownerID = ownerID
        self.title = title
        self.detail = detail
        self.category = category
        self.target = target
        self.visibility = visibility ?? GoalVisibility.default(for: category)
        self.tracking = tracking
        self.createdAt = createdAt
        self.startDate = startDate ?? createdAt
        self.isArchived = isArchived
    }
}
