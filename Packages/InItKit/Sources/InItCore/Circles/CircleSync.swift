import Foundation

/// One person in a circle, as a server-backed repository last saw them.
public struct CircleMemberEntry: Sendable, Codable, Hashable {
    public let userID: UserID
    public let role: CircleMembershipRole

    public init(userID: UserID, role: CircleMembershipRole) {
        self.userID = userID
        self.role = role
    }
}

/// The last circle state a server-backed repository received for one signed-in person, kept on the device so the lists work
/// offline. Never authoritative: the server decides, and every online read replaces it. Keys are circle id strings.
public struct CircleSnapshot: Sendable, Codable, Hashable {
    public var mine: [Circle] = []
    public var roles: [String: CircleMembershipRole] = [:]
    public var requested: Set<String> = []
    public var discoverable: [Circle] = []
    /// Members and roles per circle, as the viewer was allowed to see them.
    public var members: [String: [CircleMemberEntry]] = [:]
    /// Invite codes this person may read (members of circles that accept codes). A convenience copy of a member-readable value.
    public var inviteCodes: [String: String] = [:]
    /// Ids of circles made on this device that have been uploaded to the server (so they are not sent twice).
    public var adopted: Set<String> = []

    public init() {}
}

/// Where a server-backed circle repository keeps its offline copy. Implemented on disk in InItPersistence and in memory in
/// InItFixtures.
public protocol CircleSnapshotStoring: Sendable {
    func load(viewer: UserID) async -> CircleSnapshot
    func save(_ snapshot: CircleSnapshot, viewer: UserID) async
}

/// A circle repository seen through its capabilities, so code that is generic over `CircleManaging & CircleMembershipObserving`
/// can be handed either the on-device repository or the server-backed one without knowing which.
public struct CircleSource: CircleManaging, CircleMembershipObserving {
    private let manager: any CircleManaging
    private let observer: any CircleMembershipObserving

    public init(_ source: some CircleManaging & CircleMembershipObserving) {
        manager = source
        observer = source
    }

    public func circles(containing userID: UserID) async throws -> [Circle] {
        try await manager.circles(containing: userID)
    }

    public func discoverableCircles() async throws -> [Circle] {
        try await manager.discoverableCircles()
    }

    public func circle(id: CircleID) async throws -> Circle {
        try await manager.circle(id: id)
    }

    public func create(_ circle: Circle, ownerID: UserID) async throws {
        try await manager.create(circle, ownerID: ownerID)
    }

    public func update(_ circle: Circle, by actor: UserID) async throws {
        try await manager.update(circle, by: actor)
    }

    public func inviteCode(for circleID: CircleID, requestedBy userID: UserID) async -> String? {
        await manager.inviteCode(for: circleID, requestedBy: userID)
    }

    public func membership(of userID: UserID, in circleID: CircleID) async -> CircleMembershipStatus {
        await manager.membership(of: userID, in: circleID)
    }

    public func members(of circleID: CircleID) async -> [UserID] {
        await manager.members(of: circleID)
    }

    public func join(circleID: CircleID, userID: UserID) async throws {
        try await manager.join(circleID: circleID, userID: userID)
    }

    public func requestToJoin(circleID: CircleID, userID: UserID) async throws {
        try await manager.requestToJoin(circleID: circleID, userID: userID)
    }

    public func pendingRequests(for circleID: CircleID, requestedBy actor: UserID) async -> [UserID] {
        await manager.pendingRequests(for: circleID, requestedBy: actor)
    }

    public func resolveRequest(circleID: CircleID, userID: UserID, approve: Bool, by actor: UserID) async throws {
        try await manager.resolveRequest(circleID: circleID, userID: userID, approve: approve, by: actor)
    }

    public func redeemInvite(code: String, userID: UserID) async throws -> Circle {
        try await manager.redeemInvite(code: code, userID: userID)
    }

    public func leave(circleID: CircleID, userID: UserID) async throws {
        try await manager.leave(circleID: circleID, userID: userID)
    }

    public func removeMember(circleID: CircleID, userID: UserID, by actor: UserID) async throws {
        try await manager.removeMember(circleID: circleID, userID: userID, by: actor)
    }

    public func transferOwnership(circleID: CircleID, to newOwner: UserID, by actor: UserID) async throws {
        try await manager.transferOwnership(circleID: circleID, to: newOwner, by: actor)
    }

    public func membershipChanges(of userID: UserID, in circleID: CircleID) async -> AsyncStream<CircleMembershipStatus> {
        await observer.membershipChanges(of: userID, in: circleID)
    }
}
