import Foundation

/// Errors shared by every repository, regardless of backing store.
public enum RepositoryError: Error, Sendable, Hashable {
    case notFound
    case unauthorized
    case unavailable(reason: String)
    case notImplemented(feature: String)
}

/// Read/write access to the current user's goals and their progress entries.
public protocol GoalRepository: Sendable {
    func goals(ownedBy userID: UserID) async throws -> [Goal]
    func goal(id: GoalID) async throws -> Goal
    func save(_ goal: Goal) async throws
    func entries(for goalID: GoalID) async throws -> [ProgressEntry]
    func record(_ entry: ProgressEntry) async throws
}

/// Access to circles the user belongs to and can discover.
public protocol CircleRepository: Sendable {
    func circles(containing userID: UserID) async throws -> [Circle]
    func discoverableCircles() async throws -> [Circle]
}

public protocol ProfileRepository: Sendable {
    func profile(for userID: UserID) async throws -> UserProfile
    func update(_ profile: UserProfile) async throws
}

/// Session state. Sign-in flows arrive in a later phase; Phase 00 only needs to know who we are.
public protocol AuthRepository: Sendable {
    func currentState() async -> AuthState
    func signOut() async throws
}
