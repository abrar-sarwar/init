import Foundation
import InItCore

/// Body measurements, the optional health profile and weight plans. They stay on this device: the
/// file is left out of backups like the rest of the health data, and nothing here is uploaded.
public actor LocalHealthRecordsRepository: HealthRecordsRepository, LocalDataWiping {
    private static let key = "health-records"
    private let store: LocalStore
    private var book: HealthRecordsBook?

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> HealthRecordsBook {
        if let book {
            return book
        }
        let value = await store.load(HealthRecordsBook.self, key: Self.key) ?? HealthRecordsBook()
        if let book {
            return book
        }
        book = value
        return value
    }

    private func persist(_ value: HealthRecordsBook) async {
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

    public func measurements(for user: UserID) async -> [WeightMeasurement] {
        await loaded().measurements(for: user)
    }

    public func save(_ measurement: WeightMeasurement, now: Date) async throws {
        var value = await loaded()
        try value.save(measurement, now: now)
        await persist(value)
    }

    public func deleteMeasurement(id: UUID, owner: UserID) async throws {
        var value = await loaded()
        try value.delete(id: id, owner: owner)
        await persist(value)
    }

    public func importHealthMeasurements(_ incoming: [WeightMeasurement], for user: UserID, calendar: Calendar, now: Date) async -> Int {
        var value = await loaded()
        let added = value.importHealth(incoming, for: user, calendar: calendar, now: now)
        await persist(value)
        return added
    }

    public func lastHealthImport(for user: UserID) async -> Date? {
        await loaded().lastHealthImport[user.description]
    }

    public func profile(for user: UserID) async -> HealthProfile? {
        await loaded().profiles[user.description]
    }

    public func setProfile(_ profile: HealthProfile, for user: UserID) async {
        var value = await loaded()
        guard value.profiles[user.description] != profile else { return }
        value.profiles[user.description] = profile
        await persist(value)
    }

    public func plans(for user: UserID) async -> [WeightPlan] {
        await loaded().plans.filter { $0.ownerID == user }
    }

    public func plan(for goalID: GoalID) async -> WeightPlan? {
        await loaded().plan(for: goalID)
    }

    public func save(_ plan: WeightPlan) async {
        var value = await loaded()
        value.save(plan)
        await persist(value)
    }
}

/// Credited consistency days and earned outfits in the local development store, one account per
/// signed-in user.
/// ⚠️ Development only: with a backend the server credits days and issues outfits; the client reads.
public actor LocalRewardRepository: RewardRepository, LocalDataWiping {
    private static let key = "rewards"
    private let store: LocalStore
    private var book: RewardBook?

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> RewardBook {
        if let book {
            return book
        }
        let value = await store.load(RewardBook.self, key: Self.key) ?? RewardBook()
        if let book {
            return book
        }
        book = value
        return value
    }

    /// Applies a change and writes the file only when the account actually changed.
    private func update<T: Sendable>(_ user: UserID, _ change: @Sendable (inout RewardAccount) -> T) async -> T {
        var value = await loaded()
        let before = value
        let result = value.update(user, change)
        if value != before {
            book = value
            await store.save(value, key: Self.key)
        }
        return result
    }

    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        guard value.accounts[userID.description] != nil else { return }
        value.accounts[userID.description] = nil
        book = value
        await store.save(value, key: Self.key)
    }

    public func account(for user: UserID) async -> RewardAccount {
        await loaded().account(for: user)
    }

    @discardableResult
    public func credit(_ days: [CostumeTrackID: Set<DayKey>], to user: UserID, today: DayKey, now: Date) async -> RewardCredit {
        await update(user) { $0.credit(days, today: today, now: now) }
    }

    public func issueEntitlement(track: CostumeTrackID, outfitID: String, to user: UserID, now: Date) async -> CostumeEntitlement? {
        await update(user) { $0.issue(track: track, outfitID: outfitID, now: now) }
    }

    public func markCelebrated(track: CostumeTrackID, for user: UserID, at date: Date) async {
        await update(user) { $0.markCelebrated(track: track, at: date) }
    }

    public func markCelebrated(goal: GoalID, for user: UserID) async -> Bool {
        await update(user) { $0.markCelebrated(goal: goal) }
    }

    public func markLegacyWardrobeChecked(for user: UserID) async -> Bool {
        await update(user) { $0.markLegacyWardrobeChecked() }
    }
}
