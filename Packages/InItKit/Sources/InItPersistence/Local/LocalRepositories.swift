import Foundation
import InItCore

/// Development/offline data repositories persisted through `LocalStore`. Same contracts as the
/// Supabase implementations, so every screen works identically with or without a backend.
public actor LocalGoalRepository: GoalRepository, EntryDeleting, ArchivedGoalsProviding {
    struct Persisted: Codable, Sendable {
        var goals: [Goal] = []
        var entries: [ProgressEntry] = []
    }

    private let store: LocalStore
    private var data: Persisted?

    public init(store: LocalStore) { self.store = store }

    private func loaded() async -> Persisted {
        if let data { return data }
        let value = await store.load(Persisted.self, key: "goals") ?? Persisted()
        data = value
        return value
    }

    private func persist(_ value: Persisted) async {
        data = value
        await store.save(value, key: "goals")
    }

    public func goals(ownedBy userID: UserID) async throws -> [Goal] {
        await loaded().goals.filter { $0.ownerID == userID && !$0.isArchived }.sorted { $0.createdAt < $1.createdAt }
    }

    public func archivedGoals(ownedBy userID: UserID) async -> [Goal] {
        await loaded().goals.filter { $0.ownerID == userID && $0.isArchived }.sorted { $0.createdAt < $1.createdAt }
    }

    public func allGoals(ownedBy userID: UserID) async -> [Goal] {
        await loaded().goals.filter { $0.ownerID == userID }.sorted { $0.createdAt < $1.createdAt }
    }

    public func goal(id: GoalID) async throws -> Goal {
        guard let goal = await loaded().goals.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        return goal
    }

    public func save(_ goal: Goal) async throws {
        var value = await loaded()
        if let index = value.goals.firstIndex(where: { $0.id == goal.id }) {
            value.goals[index] = goal
        } else {
            value.goals.append(goal)
        }
        await persist(value)
    }

    public func delete(goalID: GoalID) async {
        var value = await loaded()
        value.goals.removeAll { $0.id == goalID }
        value.entries.removeAll { $0.goalID == goalID }
        await persist(value)
    }

    public func entries(for goalID: GoalID) async throws -> [ProgressEntry] {
        await loaded().entries.filter { $0.goalID == goalID }.sorted { $0.recordedAt < $1.recordedAt }
    }

    public func record(_ entry: ProgressEntry) async throws {
        var value = await loaded()
        guard value.goals.contains(where: { $0.id == entry.goalID }) else { throw RepositoryError.notFound }
        if let index = value.entries.firstIndex(where: { $0.id == entry.id }) {
            value.entries[index] = entry
        } else {
            value.entries.append(entry)
        }
        await persist(value)
    }

    public func deleteEntry(id: ProgressEntryID) async {
        var value = await loaded()
        value.entries.removeAll { $0.id == id }
        await persist(value)
    }
}

public actor LocalProfileRepository: ProfileRepository {
    private let store: LocalStore
    private var profiles: [UserProfile]?

    public init(store: LocalStore) { self.store = store }

    private func loaded() async -> [UserProfile] {
        if let profiles { return profiles }
        let value = await store.load([UserProfile].self, key: "profiles") ?? []
        profiles = value
        return value
    }

    private func persist(_ value: [UserProfile]) async {
        profiles = value
        await store.save(value, key: "profiles")
    }

    public func profile(for userID: UserID) async throws -> UserProfile {
        guard let profile = await loaded().first(where: { $0.id == userID }) else { throw RepositoryError.notFound }
        return profile
    }

    public func update(_ profile: UserProfile) async throws {
        var value = await loaded()
        if let index = value.firstIndex(where: { $0.id == profile.id }) {
            value[index] = profile
        } else {
            value.append(profile)
        }
        await persist(value)
    }

    public func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
        let lowered = handle.lowercased()
        return await !loaded().contains { $0.handle.lowercased() == lowered && $0.id != userID }
    }

    public func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
        let wanted = Set(userIDs)
        return await loaded().filter { wanted.contains($0.id) }
    }

    public func seedIfEmpty(_ seed: [UserProfile]) async {
        if await loaded().isEmpty { await persist(seed) }
    }
}

public actor LocalCircleRepository: CircleRepository {
    struct Persisted: Codable, Sendable {
        var circles: [Circle] = []
        /// user → circles they belong to
        var memberships: [UserID: [CircleID]] = [:]
    }

    private let store: LocalStore
    private var data: Persisted?

    public init(store: LocalStore) { self.store = store }

    private func loaded() async -> Persisted {
        if let data { return data }
        let value = await store.load(Persisted.self, key: "circles") ?? Persisted()
        data = value
        return value
    }

    private func persist(_ value: Persisted) async {
        data = value
        await store.save(value, key: "circles")
    }

    public func seedIfEmpty(circles: [Circle]) async {
        var value = await loaded()
        if value.circles.isEmpty {
            value.circles = circles
            await persist(value)
        }
    }

    public func circles(containing userID: UserID) async throws -> [Circle] {
        let value = await loaded()
        let ids = Set(value.memberships[userID] ?? [])
        return value.circles.filter { ids.contains($0.id) }.sorted { $0.createdAt < $1.createdAt }
    }

    public func discoverableCircles() async throws -> [Circle] {
        await loaded().circles.filter(\.visibility.isDiscoverable).sorted { $0.memberCount > $1.memberCount }
    }

    public func circle(id: CircleID) async throws -> Circle {
        guard let circle = await loaded().circles.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        return circle
    }

    public func save(_ circle: Circle) async throws {
        var value = await loaded()
        if let index = value.circles.firstIndex(where: { $0.id == circle.id }) {
            value.circles[index] = circle
        } else {
            value.circles.append(circle)
        }
        await persist(value)
    }

    public func join(circleID: CircleID, userID: UserID) async throws {
        var value = await loaded()
        guard let index = value.circles.firstIndex(where: { $0.id == circleID }) else { throw RepositoryError.notFound }
        var mine = value.memberships[userID] ?? []
        guard !mine.contains(circleID) else { return }
        mine.append(circleID)
        value.memberships[userID] = mine
        value.circles[index].memberCount += 1
        await persist(value)
    }

    public func leave(circleID: CircleID, userID: UserID) async throws {
        var value = await loaded()
        guard let index = value.circles.firstIndex(where: { $0.id == circleID }) else { throw RepositoryError.notFound }
        var mine = value.memberships[userID] ?? []
        guard mine.contains(circleID) else { return }
        mine.removeAll { $0 == circleID }
        value.memberships[userID] = mine
        value.circles[index].memberCount = max(0, value.circles[index].memberCount - 1)
        await persist(value)
    }

    public func members(of circleID: CircleID) async -> [UserID] {
        await loaded().memberships.filter { $0.value.contains(circleID) }.map(\.key)
    }
}
