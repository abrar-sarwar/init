import Foundation
import InItCore

/// Development/offline data repositories persisted through `LocalStore`. Same contracts as the
/// Supabase implementations, so every screen works identically with or without a backend.
public actor LocalGoalRepository: GoalRepository, EntryDeleting, ArchivedGoalsProviding, LocalDataWiping {
    struct Persisted: Codable, Sendable {
        var goals: [Goal] = []
        var entries: [ProgressEntry] = []
    }

    private let store: LocalStore
    private var data: Persisted? {
        didSet { entriesByGoal = nil }
    }

    /// Each goal's entries, oldest first, built from `data` on first use and dropped whenever `data` changes. Today asks
    /// for every goal's entries several times per load; without this each ask filtered and sorted every entry stored.
    private var entriesByGoal: [GoalID: [ProgressEntry]]?
    private let seed: (goals: [Goal], entries: [ProgressEntry])?
    /// Told about every saved change, for the server copy (`GoalSyncEngine`). Health readings are never reported.
    private var changeObserver: (@Sendable (GoalChange) async -> Void)?

    public func observeChanges(_ observer: (@Sendable (GoalChange) async -> Void)?) {
        changeObserver = observer
    }

    private func notify(_ change: GoalChange) async {
        await changeObserver?(change)
    }

    public init(
        store: LocalStore,
        seed: (goals: [Goal], entries: [ProgressEntry])? = nil,
        changeObserver: (@Sendable (GoalChange) async -> Void)? = nil
    ) {
        self.store = store
        self.seed = seed
        self.changeObserver = changeObserver
    }

    private func loaded() async -> Persisted {
        if let data {
            return data
        }
        var value = await store.load(Persisted.self, key: "goals") ?? Persisted()
        let health = await store.load([ProgressEntry].self, key: Self.healthKey) ?? []
        if let data {
            return data
        }
        // Entries a HealthKit read wrote live in their own file, kept out of device backups. An older "goals" file
        // may still hold some: they are moved over here, and the next write drops them from it.
        let migrating = value.entries.contains { !$0.isShareable }
        value.entries += health.filter { stored in !value.entries.contains { $0.id == stored.id } }
        var seeded = false
        if value.goals.isEmpty, let seed {
            value = Persisted(goals: seed.goals, entries: seed.entries)
            seeded = true
        }
        data = value
        if migrating || seeded {
            await persist(value)
        }
        return value
    }

    public static let healthKey = "goal-health-entries"

    /// Goals and hand-made entries go to "goals" (backed up with the device); HealthKit readings go to their
    /// own file, excluded from backups, so Health data never leaves the phone inside one.
    private func persist(_ value: Persisted) async {
        data = value
        var visible = value
        visible.entries = value.entries.filter(\.isShareable)
        await store.save(visible, key: "goals")
        await store.save(value.entries.filter { !$0.isShareable }, key: Self.healthKey, excludedFromBackup: true)
    }

    /// Removes the account's goals (archived ones too) and every check-in on them, HealthKit readings included.
    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        let owned = Set(value.goals.filter { $0.ownerID == userID }.map(\.id))
        guard !owned.isEmpty else { return }
        value.goals.removeAll { owned.contains($0.id) }
        value.entries.removeAll { owned.contains($0.goalID) }
        await persist(value)
    }

    /// Removes only the check-ins a HealthKit read wrote on the account's goals; goals and hand-made check-ins stay.
    public func wipeHealthEntries(for userID: UserID) async {
        var value = await loaded()
        let owned = Set(value.goals.filter { $0.ownerID == userID }.map(\.id))
        let before = value.entries.count
        value.entries.removeAll { owned.contains($0.goalID) && !$0.isShareable }
        guard value.entries.count != before else { return }
        await persist(value)
    }

    public func seedIfEmpty(goals: [Goal], entries: [ProgressEntry]) async {
        var value = await loaded()
        guard value.goals.isEmpty else { return }
        value.goals = goals
        value.entries = entries
        await persist(value)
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
        await notify(.goalSaved(goal.id))
    }

    public func delete(goalID: GoalID) async {
        var value = await loaded()
        value.goals.removeAll { $0.id == goalID }
        value.entries.removeAll { $0.goalID == goalID }
        await persist(value)
        await notify(.goalDeleted(goalID))
    }

    public func entries(for goalID: GoalID) async throws -> [ProgressEntry] {
        _ = await loaded()
        if let entriesByGoal {
            return entriesByGoal[goalID] ?? []
        }
        // Grouping keeps the stored order within each goal, so the sort below gives exactly what filtering did.
        var grouped: [GoalID: [ProgressEntry]] = [:]
        for entry in data?.entries ?? [] {
            grouped[entry.goalID, default: []].append(entry)
        }
        for (goal, entries) in grouped {
            grouped[goal] = entries.sorted { $0.recordedAt < $1.recordedAt }
        }
        entriesByGoal = grouped
        return grouped[goalID] ?? []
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
        if entry.isShareable {
            await notify(.entrySaved(entry.id))
        }
    }

    /// One write for the whole batch. The goal must exist, as for a single entry.
    public func record(contentsOf entries: [ProgressEntry]) async throws {
        guard !entries.isEmpty else { return }
        var value = await loaded()
        let goals = Set(value.goals.map(\.id))
        guard entries.allSatisfy({ goals.contains($0.goalID) }) else { throw RepositoryError.notFound }
        var index = Dictionary(value.entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in entries {
            if let position = index[entry.id] {
                value.entries[position] = entry
            } else {
                index[entry.id] = value.entries.count
                value.entries.append(entry)
            }
        }
        await persist(value)
        for entry in entries where entry.isShareable {
            await notify(.entrySaved(entry.id))
        }
    }

    public func deleteEntry(id: ProgressEntryID) async {
        var value = await loaded()
        let removed = value.entries.first { $0.id == id }
        value.entries.removeAll { $0.id == id }
        await persist(value)
        if let removed, removed.isShareable {
            await notify(.entryDeleted(id, goal: removed.goalID))
        }
    }
}

extension LocalGoalRepository: GoalSyncLocal {
    public func syncableGoals(ownedBy owner: UserID) async -> [Goal] {
        await loaded().goals.filter { $0.ownerID == owner }
    }

    /// Check-ins on the owner's goals, without HealthKit readings: those stay on the device and are read again
    /// from Health on another one.
    public func syncableEntries(ownedBy owner: UserID) async -> [ProgressEntry] {
        let value = await loaded()
        let owned = Set(value.goals.filter { $0.ownerID == owner }.map(\.id))
        return value.entries.filter { owned.contains($0.goalID) && $0.isShareable }
    }

    public func mergeRemote(
        _ snapshot: GoalBackupSnapshot,
        owner: UserID,
        pendingGoals: Set<GoalID>,
        pendingEntries: Set<ProgressEntryID>
    ) async {
        var value = await loaded()
        var changed = false
        for goal in snapshot.goals where goal.ownerID == owner && !pendingGoals.contains(goal.id) {
            if let index = value.goals.firstIndex(where: { $0.id == goal.id }) {
                if value.goals[index] != goal {
                    value.goals[index] = goal
                    changed = true
                }
            } else {
                value.goals.append(goal)
                changed = true
            }
        }
        for id in snapshot.deletedGoalIDs where !pendingGoals.contains(id) {
            guard value.goals.contains(where: { $0.id == id && $0.ownerID == owner }) else { continue }
            value.goals.removeAll { $0.id == id }
            value.entries.removeAll { $0.goalID == id }
            changed = true
        }
        let goalIDs = Set(value.goals.filter { $0.ownerID == owner }.map(\.id))
        for entry in snapshot.entries where goalIDs.contains(entry.goalID) && !pendingEntries.contains(entry.id) && entry.isShareable {
            if let index = value.entries.firstIndex(where: { $0.id == entry.id }) {
                if value.entries[index] != entry {
                    value.entries[index] = entry
                    changed = true
                }
            } else {
                value.entries.append(entry)
                changed = true
            }
        }
        for id in snapshot.deletedEntryIDs where !pendingEntries.contains(id) {
            let before = value.entries.count
            value.entries.removeAll { $0.id == id && goalIDs.contains($0.goalID) && $0.isShareable }
            changed = changed || value.entries.count != before
        }
        if changed {
            await persist(value)
        }
    }
}

/// Signing out clears the Health readings on an account's goals but keeps the goals themselves.
public struct GoalHealthEntryWiper: LocalDataWiping {
    private let goals: LocalGoalRepository

    public init(goals: LocalGoalRepository) {
        self.goals = goals
    }

    public func wipeLocalData(for userID: UserID) async {
        await goals.wipeHealthEntries(for: userID)
    }
}

public actor LocalProfileRepository: ProfileRepository, LocalDataWiping {
    private let store: LocalStore
    private var profiles: [UserProfile]?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        profiles = nil
    }

    private let seed: [UserProfile]

    public init(store: LocalStore, seed: [UserProfile] = []) {
        self.store = store
        self.seed = seed
    }

    private func loaded() async -> [UserProfile] {
        if let profiles {
            return profiles
        }
        var value = await store.load([UserProfile].self, key: "profiles") ?? []
        if let profiles {
            return profiles
        }
        if value.isEmpty, !seed.isEmpty {
            value = seed
            await store.save(value, key: "profiles")
        }
        // Photos and banners are files in this store's media folder. iOS can move the app's container on an update or
        // restore, so a stored file URL is pointed back into the folder where the file now is.
        let media = store.mediaDirectory
        for index in value.indices {
            value[index].avatarURL = MediaLocation.rebased(value[index].avatarURL, into: media)
            value[index].bannerURL = MediaLocation.rebased(value[index].bannerURL, into: media)
        }
        profiles = value
        return value
    }

    private func persist(_ value: [UserProfile]) async {
        profiles = value
        await store.save(value, key: "profiles")
    }

    /// Removes this account's profile; other accounts' profiles stay.
    public func wipeLocalData(for userID: UserID) async {
        let kept = await loaded().filter { $0.id != userID }
        await persist(kept)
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
        if await loaded().isEmpty {
            await persist(seed)
        }
    }
}
