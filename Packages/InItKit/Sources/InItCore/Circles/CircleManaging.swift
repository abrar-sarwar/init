import Foundation

/// Full circle lifecycle. Local in development; Supabase with RLS later (roadmap 03-13, 02-01).
public protocol CircleManaging: CircleRepository {
    func circle(id: CircleID) async throws -> Circle
    func create(_ circle: Circle, ownerID: UserID) async throws
    /// Owner/admin only.
    func update(_ circle: Circle, by actor: UserID) async throws
    /// Invite code, visible to members of circles that accept codes.
    func inviteCode(for circleID: CircleID, requestedBy userID: UserID) async -> String?
    func membership(of userID: UserID, in circleID: CircleID) async -> CircleMembershipStatus
    func members(of circleID: CircleID) async -> [UserID]
    func join(circleID: CircleID, userID: UserID) async throws
    func requestToJoin(circleID: CircleID, userID: UserID) async throws
    func pendingRequests(for circleID: CircleID, requestedBy actor: UserID) async -> [UserID]
    func resolveRequest(circleID: CircleID, userID: UserID, approve: Bool, by actor: UserID) async throws
    func redeemInvite(code: String, userID: UserID) async throws -> Circle
    func leave(circleID: CircleID, userID: UserID) async throws
    func removeMember(circleID: CircleID, userID: UserID, by actor: UserID) async throws
    /// Owner only: hands the circle to another member, who becomes owner; the former owner becomes an admin. Lets an
    /// owner leave afterwards.
    func transferOwnership(circleID: CircleID, to newOwner: UserID, by actor: UserID) async throws
}

public extension CircleManaging {
    /// Repositories that cannot move ownership refuse rather than pretend.
    func transferOwnership(circleID _: CircleID, to _: UserID, by _: UserID) async throws {
        throw CircleError.notAllowed
    }
}

/// Optional live membership updates. Remote implementations must also enforce authorization server-side.
public protocol CircleMembershipObserving: Sendable {
    func membershipChanges(of userID: UserID, in circleID: CircleID) async -> AsyncStream<CircleMembershipStatus>
}

public enum CircleError: Error, Sendable, Hashable, LocalizedError {
    case invalidCode
    case full
    case notAllowed
    case ownerCannotLeave
    case limitBelowMembers
    case noSuchRequest
    /// Too many wrong invite codes in a short time; try again in a few minutes.
    case tooManyAttempts

    public var errorDescription: String? {
        switch self {
        case .invalidCode: "That invite code doesn't match any circle."
        case .full: "This circle is full."
        case .notAllowed: "You don't have permission to do that."
        case .ownerCannotLeave: "Transfer ownership before leaving your circle."
        case .limitBelowMembers: "The member limit can't be lower than the current number of members."
        case .noSuchRequest: "That request is no longer pending."
        case .tooManyAttempts: "Too many tries. Wait a few minutes and try again."
        }
    }
}
