import Foundation
import InItCore

/// Where the circle wrapper sends events. Set once the app's dependencies exist (the wrapper has to be
/// created first, because it is one of them).
public final class AchievementPublishingHook: @unchecked Sendable {
    private let lock = NSLock()
    private var publish: (@Sendable (UserID, [AchievementEvent]) async -> Void)?

    public init() {}

    public func connect(_ publish: @escaping @Sendable (UserID, [AchievementEvent]) async -> Void) {
        lock.withLock { self.publish = publish }
    }

    func send(_ events: [AchievementEvent], for userID: UserID) async {
        let target = lock.withLock { publish }
        await target?(userID, events)
    }
}

/// Wraps the circle lifecycle so creating, joining or redeeming an invite into a circle publishes the
/// achievement event at the moment it happens, with no change to any circle screen. Everything else is
/// passed straight through.
public struct AchievementCircleManager<Base: CircleManaging & CircleMembershipObserving>: CircleManaging, CircleMembershipObserving {
    private let base: Base
    private let hook: AchievementPublishingHook
    private let now: @Sendable () -> Date

    public init(_ base: Base, hook: AchievementPublishingHook, now: @escaping @Sendable () -> Date = { Date() }) {
        self.base = base
        self.hook = hook
        self.now = now
    }

    // MARK: Observed

    public func create(_ circle: Circle, ownerID: UserID) async throws {
        try await base.create(circle, ownerID: ownerID)
        await hook.send([
            .circleCreated(circleID: circle.id, at: circle.createdAt),
            .circleJoined(circleID: circle.id, at: circle.createdAt, atCreation: true),
        ], for: ownerID)
    }

    public func join(circleID: CircleID, userID: UserID) async throws {
        try await base.join(circleID: circleID, userID: userID)
        await joined(circleID, userID: userID)
    }

    public func redeemInvite(code: String, userID: UserID) async throws -> Circle {
        let circle = try await base.redeemInvite(code: code, userID: userID)
        await joined(circle.id, userID: userID, createdAt: circle.createdAt)
        return circle
    }

    private func joined(_ circleID: CircleID, userID: UserID, createdAt: Date? = nil) async {
        let moment = now()
        let created: Date? = if let createdAt {
            createdAt
        } else {
            try? await base.circle(id: circleID).createdAt
        }
        // "In a circle at creation": joined within its first five minutes.
        let atCreation = created.map { moment.timeIntervalSince($0) <= 300 } ?? false
        await hook.send([.circleJoined(circleID: circleID, at: moment, atCreation: atCreation)], for: userID)
    }

    // MARK: Passed through

    public func circles(containing userID: UserID) async throws -> [Circle] {
        try await base.circles(containing: userID)
    }

    public func discoverableCircles() async throws -> [Circle] {
        try await base.discoverableCircles()
    }

    public func circle(id: CircleID) async throws -> Circle {
        try await base.circle(id: id)
    }

    public func update(_ circle: Circle, by actor: UserID) async throws {
        try await base.update(circle, by: actor)
    }

    public func inviteCode(for circleID: CircleID, requestedBy userID: UserID) async -> String? {
        await base.inviteCode(for: circleID, requestedBy: userID)
    }

    public func membership(of userID: UserID, in circleID: CircleID) async -> CircleMembershipStatus {
        await base.membership(of: userID, in: circleID)
    }

    public func members(of circleID: CircleID) async -> [UserID] {
        await base.members(of: circleID)
    }

    public func transferOwnership(circleID: CircleID, to newOwner: UserID, by actor: UserID) async throws {
        try await base.transferOwnership(circleID: circleID, to: newOwner, by: actor)
    }

    public func requestToJoin(circleID: CircleID, userID: UserID) async throws {
        try await base.requestToJoin(circleID: circleID, userID: userID)
    }

    public func pendingRequests(for circleID: CircleID, requestedBy actor: UserID) async -> [UserID] {
        await base.pendingRequests(for: circleID, requestedBy: actor)
    }

    public func resolveRequest(circleID: CircleID, userID: UserID, approve: Bool, by actor: UserID) async throws {
        try await base.resolveRequest(circleID: circleID, userID: userID, approve: approve, by: actor)
    }

    public func leave(circleID: CircleID, userID: UserID) async throws {
        try await base.leave(circleID: circleID, userID: userID)
    }

    public func removeMember(circleID: CircleID, userID: UserID, by actor: UserID) async throws {
        try await base.removeMember(circleID: circleID, userID: userID, by: actor)
    }

    public func membershipChanges(of userID: UserID, in circleID: CircleID) async -> AsyncStream<CircleMembershipStatus> {
        await base.membershipChanges(of: userID, in: circleID)
    }
}
