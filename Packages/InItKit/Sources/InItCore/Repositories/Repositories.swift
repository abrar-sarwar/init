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
    /// Records several entries for one goal at once (an import). Same result as recording them one by one, in order;
    /// a store that saves to disk writes once instead of once per entry.
    func record(contentsOf entries: [ProgressEntry]) async throws
}

public extension GoalRepository {
    func record(contentsOf entries: [ProgressEntry]) async throws {
        for entry in entries {
            try await record(entry)
        }
    }
}

/// Access to circles the user belongs to and can discover.
public protocol CircleRepository: Sendable {
    func circles(containing userID: UserID) async throws -> [Circle]
    func discoverableCircles() async throws -> [Circle]
}

public protocol ProfileRepository: Sendable {
    func profile(for userID: UserID) async throws -> UserProfile
    func update(_ profile: UserProfile) async throws
    func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool
    func profiles(for userIDs: [UserID]) async throws -> [UserProfile]
    /// Sets or clears one picture (`.avatar` or `.banner`) of a person's own profile and nothing else, so a
    /// whole-profile save elsewhere cannot undo it (on the server, `set_own_profile_picture`, migration 0034).
    func setPicture(_ url: URL?, kind: MediaKind, for userID: UserID) async throws
}

public extension ProfileRepository {
    /// On a store that keeps whole profiles: the latest profile with that one picture changed.
    func setPicture(_ url: URL?, kind: MediaKind, for userID: UserID) async throws {
        guard kind == .avatar || kind == .banner else { throw MediaError.unsupported }
        var profile = try await profile(for: userID)
        profile.setPicture(url, kind: kind)
        try await update(profile)
    }
}

/// Account lifecycle. Implementations: Supabase Auth (production), a local development store.
public protocol AuthRepository: Sendable {
    func currentState() async -> AuthState
    func signUp(email: String, password: String) async throws -> AuthSession
    func signIn(email: String, password: String) async throws -> AuthSession
    /// Exchanges a provider identity token for a session, creating the account on first use and
    /// linking to an existing account with the same verified email.
    func signIn(with credential: FederatedCredential) async throws -> AuthSession
    func signOut() async throws
    /// Deletes the account where it lives. Throws `AccountDeletionError` when nothing was deleted; a throw never
    /// means a half-deleted account.
    func deleteAccount() async throws
}

/// Repositories that let the owner delete a progress entry (corrections). Remote implementations
/// enforce ownership server-side.
public protocol EntryDeleting: Sendable {
    func deleteEntry(id: ProgressEntryID) async
}

/// Repositories that can list a user's archived goals so they can be restored.
public protocol ArchivedGoalsProviding: Sendable {
    func archivedGoals(ownedBy userID: UserID) async -> [Goal]
}
