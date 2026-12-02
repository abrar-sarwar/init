import Foundation

/// A person's choice about whether others can find a commitment through matching.
public enum MatchingConsent: String, Sendable, Codable, Hashable, CaseIterable {
    /// Not decided. Nothing is published.
    case unset
    case allowed
    case declined

    public static func suggestedDefault(for category: GoalCategory, title: String) -> MatchingConsent {
        // The editor's switch starts off for anything that could be sensitive and on for the rest. Neither is a
        // consent until the person saves.
        category.isSensitiveByDefault || SensitiveMetricTag.looksBodyRelated(title: title) ? .unset : .allowed
    }
}

public typealias DiscoverableSignalID = Identifier<DiscoverableGoalSignal>

/// What other people's devices learn about a discoverable commitment: derived meaning only. Never the title, the
/// description, the unit label or the person's progress.
public struct DiscoverableGoalSignal: Identifiable, Sendable, Codable, Hashable {
    public let id: DiscoverableSignalID
    public let ownerID: UserID
    public let goalID: GoalID
    public var features: GoalFeatures
    public var publishedAt: Date

    public init(
        id: DiscoverableSignalID = DiscoverableSignalID(),
        ownerID: UserID,
        goalID: GoalID,
        features: GoalFeatures,
        publishedAt: Date
    ) {
        self.id = id
        self.ownerID = ownerID
        self.goalID = goalID
        self.features = features
        self.publishedAt = publishedAt
    }
}

public enum DiscoverabilityPolicy {
    /// The signal a goal is allowed to publish, or `nil`. Requires the person's explicit consent for every goal.
    /// Sensitive goals carry no amounts and no concept detail beyond the area (see `GoalFeatures.label`).
    public static func signal(for goal: Goal, now: Date) -> DiscoverableGoalSignal? {
        guard goal.matchingConsent == .allowed, !goal.isArchived else { return nil }
        let features = GoalFeatureExtractor.features(for: goal)
        guard !features.isLimit, features.primary != nil else { return nil }
        // A sensitive goal publishes its area and never its measure or size: nothing here describes the person's body.
        let shared = features.isSensitive
            ? GoalFeatures(concepts: features.concepts, domain: features.domain, measure: .unknown, isSensitive: true)
            : features
        return DiscoverableGoalSignal(ownerID: goal.ownerID, goalID: goal.id, features: shared, publishedAt: now)
    }
}

/// Where discoverable signals live. In memory and local on the device; the server holds them under row-level
/// security (friends and circle-mates only, blocks respected).
public protocol GoalDiscoveryRepository: Sendable {
    func publish(_ signal: DiscoverableGoalSignal) async throws
    func withdraw(goalID: GoalID, owner: UserID) async throws
    /// Signals the viewer may see: friends' and circle-mates', minus blocked people and the viewer's own.
    func signals(visibleTo viewer: UserID) async throws -> [DiscoveredSignal]
}

public struct DiscoveredSignal: Sendable, Hashable {
    public enum Proximity: Sendable, Hashable { case friend, circleMate(shared: Int) }
    public let signal: DiscoverableGoalSignal
    public let proximity: Proximity
    public let sharedCircles: [CircleID]

    public init(signal: DiscoverableGoalSignal, proximity: Proximity, sharedCircles: [CircleID] = []) {
        self.signal = signal
        self.proximity = proximity
        self.sharedCircles = sharedCircles
    }
}

/// Matches the viewer dismissed, so they are not offered again for a while.
public protocol MatchDismissalStore: Sendable {
    func dismiss(key: String, until: Date) async
    func isDismissed(key: String, now: Date) async -> Bool
    /// Marks that a match was opened, for ranking: people you have engaged with rank higher.
    func recordEngagement(with user: UserID, now: Date) async
    func engagementCount(with user: UserID) async -> Int
}
