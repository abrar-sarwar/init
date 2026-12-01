import Foundation
import InItCore

/// In-memory `GoalRepository`. Used for previews, tests and offline development.
public actor InMemoryGoalRepository: GoalRepository {
    private var goals: [GoalID: Goal]
    private var entries: [ProgressEntry]

    public init(goals: [Goal] = [], entries: [ProgressEntry] = []) {
        self.goals = Dictionary(uniqueKeysWithValues: goals.map { ($0.id, $0) })
        self.entries = entries
    }

    public func goals(ownedBy userID: UserID) async throws -> [Goal] {
        goals.values.filter { $0.ownerID == userID && !$0.isArchived }.sorted { $0.createdAt < $1.createdAt }
    }

    public func goal(id: GoalID) async throws -> Goal {
        guard let goal = goals[id] else { throw RepositoryError.notFound }
        return goal
    }

    public func save(_ goal: Goal) async throws {
        goals[goal.id] = goal
    }

    public func entries(for goalID: GoalID) async throws -> [ProgressEntry] {
        entries.filter { $0.goalID == goalID }.sorted { $0.recordedAt < $1.recordedAt }
    }

    public func record(_ entry: ProgressEntry) async throws {
        guard goals[entry.goalID] != nil else { throw RepositoryError.notFound }
        // Same id = same entry: recording again replaces it, which is what makes imports idempotent.
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
    }
}

/// Corrections work in previews and tests the way they do on the device store.
extension InMemoryGoalRepository: EntryDeleting, ArchivedGoalsProviding {
    public func deleteEntry(id: ProgressEntryID) async {
        entries.removeAll { $0.id == id }
    }

    public func archivedGoals(ownedBy userID: UserID) async -> [Goal] {
        goals.values.filter { $0.ownerID == userID && $0.isArchived }.sorted { $0.createdAt < $1.createdAt }
    }
}

public actor InMemoryCircleRepository: CircleRepository {
    private let memberships: [UserID: [Circle]]
    private let discoverable: [Circle]

    public init(memberships: [UserID: [Circle]] = [:], discoverable: [Circle] = []) {
        self.memberships = memberships
        self.discoverable = discoverable
    }

    public func circles(containing userID: UserID) async throws -> [Circle] {
        memberships[userID] ?? []
    }

    public func discoverableCircles() async throws -> [Circle] {
        discoverable.filter(\.visibility.isDiscoverable)
    }
}

public actor InMemoryProfileRepository: ProfileRepository {
    private var profiles: [UserID: UserProfile]

    public init(profiles: [UserProfile] = []) {
        self.profiles = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
    }

    public func profile(for userID: UserID) async throws -> UserProfile {
        guard let profile = profiles[userID] else { throw RepositoryError.notFound }
        return profile
    }

    public func update(_ profile: UserProfile) async throws {
        profiles[profile.id] = profile
    }

    public func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
        !profiles.values.contains { $0.handle.lowercased() == handle.lowercased() && $0.id != userID }
    }

    public func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
        userIDs.compactMap { profiles[$0] }
    }
}

/// Auth repository for previews and tests with no backend. Reports `.offline` so the UI can say so honestly.
public struct OfflineAuthRepository: AuthRepository {
    public init() {}
    public func currentState() async -> AuthState {
        .offline
    }

    public func signUp(
        email: String,
        password: String
    ) async throws -> AuthSession {
        throw AuthError.unavailable(reason: "No backend configured.")
    }

    public func signIn(
        email: String,
        password: String
    ) async throws -> AuthSession {
        throw AuthError.unavailable(reason: "No backend configured.")
    }

    public func signIn(with _: FederatedCredential) async throws -> AuthSession {
        throw AuthError.unavailable(reason: "No backend configured.")
    }

    public func signOut() async throws {}
    public func deleteAccount() async throws {
        throw AuthError.unavailable(reason: "No backend configured.")
    }
}

/// Scriptable auth for tests and previews: a fixed signed-in session.
public struct FixedSessionAuthRepository: AuthRepository {
    public let session: AuthSession
    public init(session: AuthSession) {
        self.session = session
    }

    public func currentState() async -> AuthState {
        .signedIn(session)
    }

    public func signUp(email: String, password: String) async throws -> AuthSession {
        session
    }

    public func signIn(email: String, password: String) async throws -> AuthSession {
        session
    }

    public func signIn(with _: FederatedCredential) async throws -> AuthSession {
        session
    }

    public func signOut() async throws {}
    public func deleteAccount() async throws {}
}

/// Rule-based stand-in for Milo's intelligence. Deterministic and side-effect free.
public struct FixtureMiloGuidance: MiloGuidanceProviding {
    public init() {}

    public func suggestions(for goals: [Goal], snapshots: [ProgressSnapshot]) async throws -> [MiloSuggestion] {
        var result: [MiloSuggestion] = []
        let byID = Dictionary(uniqueKeysWithValues: goals.map { ($0.id, $0) })

        for snapshot in snapshots {
            guard let goal = byID[snapshot.goalID] else { continue }
            if snapshot.isComplete {
                result.append(MiloSuggestion(
                    kind: .encouragement,
                    headline: "\(goal.title): done!",
                    body: "You hit your target for this period. That's the whole game.",
                    goalID: goal.id
                ))
            } else if snapshot.completionFraction >= 0.5 {
                result.append(MiloSuggestion(
                    kind: .nudge,
                    headline: "Over halfway on \(goal.title)",
                    body: "A little more gets you there. Want to log a check-in?",
                    goalID: goal.id
                ))
            } else if let streak = snapshot.currentStreak, streak >= 3 {
                result.append(MiloSuggestion(
                    kind: .insight,
                    headline: "\(streak)-period streak on \(goal.title)",
                    body: "Streaks are built on easy days. Keep today small and doable.",
                    goalID: goal.id
                ))
            }
        }

        if result.isEmpty {
            result.append(MiloSuggestion(
                kind: .goalIdea,
                headline: "Pick one thing for this week",
                body: "Small, specific and yours. I'll help you shape it."
            ))
        }
        return result
    }

    public func mood(for snapshots: [ProgressSnapshot]) -> MiloMood {
        guard !snapshots.isEmpty else { return .thinking }
        if snapshots.contains(where: \.isComplete) {
            return .cheering
        }
        let average = snapshots.reduce(0) { $0 + $1.completionFraction } / Double(snapshots.count)
        return average >= 0.4 ? .happy : .thinking
    }
}

/// Media repository for previews and tests: files land in a temporary directory.
public struct InMemoryMediaRepository: MediaRepository {
    private let directory: URL
    public init() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("init-media", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func store(_ data: Data, kind: MediaKind, fileExtension: String, ownerID: UserID) async throws -> URL {
        guard data.count <= kind.maxBytes else { throw MediaError.tooLarge(limitBytes: kind.maxBytes) }
        let url = directory.appendingPathComponent("\(UUID().uuidString).\(fileExtension)")
        try data.write(to: url)
        return url
    }

    public func delete(_ url: URL) async {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Scripted step source for previews, tests and UI tests. Clearly not real health data.
public actor FakeStepProvider: ActivityTrackingProviding {
    private var state: TrackingAccess
    private var steps: Double

    public init(access: TrackingAccess = .notRequested, steps: Double = 6240) {
        state = access
        self.steps = steps
    }

    public var access: TrackingAccess {
        state
    }

    public func requestAccess() async throws {
        state = .requested
    }

    public func stepCount(from _: Date, to _: Date) async throws -> Double {
        steps
    }

    public func setSteps(_ value: Double) {
        steps = value
    }
}
