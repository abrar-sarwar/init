import Foundation
import InItCore

/// Break and end-of-session notifications for a focus session. The app asks for permission only when someone starts a session
/// and turns reminders on, never at launch.
public protocol FocusNotifying: Sendable {
    func schedule(_ notifications: [FocusNotification]) async
    func cancelAll() async
}

public struct FocusNotification: Sendable, Hashable {
    public enum Kind: String, Sendable { case breakStarts, focusResumes, sessionEnds }
    public let id: String
    public let kind: Kind
    public let at: Date
    public let title: String
    public let body: String
}

/// What signals look like with no backend: nobody to match with.
public struct EmptyGoalDiscovery: GoalDiscoveryRepository {
    public init() {}
    public func publish(_: DiscoverableGoalSignal) async throws {}
    public func withdraw(goalID _: GoalID, owner _: UserID) async throws {}
    public func signals(visibleTo _: UserID) async throws -> [DiscoveredSignal] {
        []
    }
}

/// Dismissals kept for the life of the process, when nothing durable is wired.
public actor EphemeralMatchDismissals: MatchDismissalStore {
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
