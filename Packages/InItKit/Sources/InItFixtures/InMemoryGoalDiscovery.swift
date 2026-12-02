import Foundation
import InItCore

/// Discoverable signals held in memory, with a small friend and circle graph for previews and tests. Real data comes from
/// the server, which decides who can see what; this mirrors those rules (friends and circle-mates only, blocks respected).
public actor InMemoryGoalDiscovery: GoalDiscoveryRepository {
    private var signals: [GoalID: DiscoverableGoalSignal] = [:]
    private var friendPairs: Set<Set<UserID>> = []
    private var circleMembers: [CircleID: Set<UserID>] = [:]
    private var blockedPairs: Set<Set<UserID>> = []

    public init() {}

    public func addFriendship(_ a: UserID, _ b: UserID) {
        friendPairs.insert([a, b])
    }

    public func addCircle(_ id: CircleID, members: [UserID]) {
        circleMembers[id] = Set(members)
    }

    public func block(_ a: UserID, _ b: UserID) {
        blockedPairs.insert([a, b])
    }

    public func publish(_ signal: DiscoverableGoalSignal) {
        signals[signal.goalID] = signal
    }

    public func withdraw(goalID: GoalID, owner: UserID) {
        if signals[goalID]?.ownerID == owner {
            signals[goalID] = nil
        }
    }

    public func signals(visibleTo viewer: UserID) -> [DiscoveredSignal] {
        let myCircles = circleMembers.filter { $0.value.contains(viewer) }.map(\.key)
        return signals.values.compactMap { signal in
            let owner = signal.ownerID
            guard owner != viewer, !blockedPairs.contains([viewer, owner]) else { return nil }
            let shared = myCircles.filter { circleMembers[$0]?.contains(owner) == true }
            if friendPairs.contains([viewer, owner]) {
                return DiscoveredSignal(signal: signal, proximity: .friend, sharedCircles: shared)
            }
            if !shared.isEmpty {
                return DiscoveredSignal(signal: signal, proximity: .circleMate(shared: shared.count), sharedCircles: shared)
            }
            return nil
        }
        .sorted { $0.signal.publishedAt > $1.signal.publishedAt }
    }
}

public actor InMemoryMatchDismissalStore: MatchDismissalStore {
    private var dismissed: [String: Date] = [:]
    private var engagement: [UserID: Int] = [:]

    public init() {}

    public func dismiss(key: String, until: Date) {
        dismissed[key] = until
    }

    public func isDismissed(key: String, now: Date) -> Bool {
        dismissed[key].map { $0 > now } ?? false
    }

    public func recordEngagement(with user: UserID, now _: Date) {
        engagement[user, default: 0] += 1
    }

    public func engagementCount(with user: UserID) -> Int {
        engagement[user] ?? 0
    }
}
