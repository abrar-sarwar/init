import Foundation
import InItCore

/// Shared goals, links and gardens in the local development store.
/// ⚠️ Development only: with a backend, who may link what is decided on the server.
public actor LocalCollectiveRepository: CollectiveRepository {
    private static let key = "collective"
    private let store: LocalStore
    private let seed: CollectiveBook?
    private var book: CollectiveBook?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        book = nil
    }

    /// - Parameter seed: labelled sample data used when nothing has been stored yet (development only).
    public init(store: LocalStore, seed: CollectiveBook? = nil) {
        self.store = store
        self.seed = seed
    }

    private func loaded() async -> CollectiveBook {
        if let book {
            return book
        }
        let value = await store.load(CollectiveBook.self, key: Self.key) ?? seed ?? CollectiveBook()
        if let book {
            return book
        }
        book = value
        return value
    }

    private func persist(_ value: CollectiveBook) async {
        book = value
        await store.save(value, key: Self.key)
    }

    public func circleGoals(in circle: CircleID) async -> [CircleGoal] {
        await loaded().goals.filter { $0.circleID == circle }
    }

    public func save(_ goal: CircleGoal) async {
        var value = await loaded()
        value.save(goal)
        await persist(value)
    }

    public func shares(in circle: CircleID) async -> [CommitmentShare] {
        await loaded().shares.filter { $0.circleID == circle }
    }

    public func shares(ownedBy user: UserID) async -> [CommitmentShare] {
        await loaded().shares.filter { $0.ownerID == user }
    }

    public func add(_ share: CommitmentShare) async {
        var value = await loaded()
        value.add(share)
        await persist(value)
    }

    public func endShare(goalID: GoalID, circleGoalID: CircleGoalID, at date: Date) async {
        var value = await loaded()
        value.endShare(goalID: goalID, circleGoalID: circleGoalID, at: date)
        await persist(value)
    }

    public func endShares(ownedBy user: UserID, in circle: CircleID, at date: Date) async {
        var value = await loaded()
        value.endShares(ownedBy: user, in: circle, at: date)
        await persist(value)
    }

    public func growth(for circle: CircleID) async -> CircleGrowth {
        await loaded().growth[circle.description] ?? CircleGrowth()
    }

    public func saveGrowth(_ growth: CircleGrowth, for circle: CircleID) async {
        var value = await loaded()
        guard value.growth[circle.description] != growth else { return }
        value.growth[circle.description] = growth
        await persist(value)
    }

    public func seenMilestones(in circle: CircleID, by user: UserID) async -> Int? {
        await loaded().seenMilestones[CollectiveBook.seenKey(circle, user)]
    }

    public func setSeenMilestones(_ count: Int, in circle: CircleID, by user: UserID) async {
        var value = await loaded()
        let key = CollectiveBook.seenKey(circle, user)
        guard value.seenMilestones[key] != count else { return }
        value.seenMilestones[key] = count
        await persist(value)
    }
}

/// Meal records and nutrition targets. They stay on this device: there is no server table for them,
/// and the file is left out of backups like the rest of the health-adjacent data.
public actor LocalNutritionRepository: NutritionRepository, LocalDataWiping {
    private static let key = "nutrition"
    private let store: LocalStore
    private var book: NutritionBook?

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> NutritionBook {
        if let book {
            return book
        }
        let value = await store.load(NutritionBook.self, key: Self.key) ?? NutritionBook()
        if let book {
            return book
        }
        book = value
        return value
    }

    private func persist(_ value: NutritionBook) async {
        book = value
        await store.save(value, key: Self.key, excludedFromBackup: true)
    }

    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        let before = value
        value.removeAll(for: userID)
        guard value != before else { return }
        await persist(value)
    }

    public func entries(for user: UserID, in interval: DateInterval) async -> [NutritionEntry] {
        await loaded().entries(for: user, in: interval)
    }

    public func save(_ entry: NutritionEntry) async throws {
        var value = await loaded()
        try value.save(entry)
        await persist(value)
    }

    public func delete(id: UUID, owner: UserID) async throws {
        var value = await loaded()
        try value.delete(id: id, owner: owner)
        await persist(value)
    }

    public func target(for user: UserID) async -> NutritionTarget? {
        await loaded().targets[user.description]
    }

    public func setTarget(_ target: NutritionTarget?, for user: UserID) async {
        var value = await loaded()
        value.targets[user.description] = target
        await persist(value)
    }

    public func importHealthRecords(_ entries: [NutritionEntry], for user: UserID) async -> Int {
        var value = await loaded()
        let added = value.importHealthRecords(entries, for: user)
        if added > 0 {
            await persist(value)
        }
        return added
    }

    public func isInUse(by user: UserID) async -> Bool {
        await loaded().isInUse(by: user)
    }

    public func settings(for user: UserID) async -> NutritionSettings {
        await loaded().settings(for: user)
    }

    public func setSettings(_ settings: NutritionSettings, for user: UserID) async {
        var value = await loaded()
        guard value.settings(for: user) != settings else { return }
        value.setSettings(settings, for: user)
        await persist(value)
    }

    public func savedMeals(for user: UserID) async -> [SavedMeal] {
        await loaded().savedMeals(for: user)
    }

    public func save(_ meal: SavedMeal) async {
        var value = await loaded()
        value.save(meal)
        await persist(value)
    }

    public func deleteSavedMeal(id: UUID, owner: UserID) async {
        var value = await loaded()
        value.deleteSavedMeal(id: id, owner: owner)
        await persist(value)
    }
}

/// Each account's Today dashboard arrangement.
public actor LocalDashboardStore: DashboardStoring, LocalDataWiping {
    /// One account's arrangement, or nothing when it can't be read.
    private struct Tolerant: Decodable {
        let configuration: DashboardConfiguration?
        init(from decoder: any Decoder) throws {
            configuration = try? decoder.singleValueContainer().decode(DashboardConfiguration.self)
        }
    }

    private static let key = "dashboards"
    private let store: LocalStore
    private var configurations: [String: DashboardConfiguration]?

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> [String: DashboardConfiguration] {
        if let configurations {
            return configurations
        }
        // Each account's entry is read on its own: one that can't be read is dropped, never the others.
        let entries = await store.load([String: Tolerant].self, key: Self.key) ?? [:]
        let value = entries.compactMapValues(\.configuration)
        if let configurations {
            return configurations
        }
        configurations = value
        return value
    }

    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        guard value[userID.description] != nil else { return }
        value[userID.description] = nil
        configurations = value
        await store.save(value, key: Self.key)
    }

    public func configuration(for user: UserID) async -> DashboardConfiguration? {
        await loaded()[user.description]
    }

    public func save(_ configuration: DashboardConfiguration, for user: UserID) async {
        var value = await loaded()
        value[user.description] = configuration
        configurations = value
        await store.save(value, key: Self.key)
    }
}
