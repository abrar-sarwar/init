import Foundation
import InItCore

/// Earned achievements and owned cosmetics in the local development store.
/// ⚠️ Development only: a real backend decides what has been earned; the client never does.
public actor LocalAchievementRepository: AchievementRepository, LocalDataWiping {
    struct Persisted: Codable, Sendable {
        /// Bumped when the shape changes; older files are read with defaults, never discarded.
        var schemaVersion = 1
        var earned: [String: [EarnedAchievement]] = [:]
        var owned: [String: [CosmeticRef]] = [:]
    }

    private static let key = "achievements"
    private let store: LocalStore
    private var data: Persisted?

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> Persisted {
        if let data {
            return data
        }
        let value = await store.load(Persisted.self, key: Self.key) ?? Persisted()
        if let data {
            return data
        }
        data = value
        return value
    }

    private func persist(_ value: Persisted) async {
        data = value
        await store.save(value, key: Self.key)
    }

    public func wipeLocalData(for userID: UserID) async {
        var value = await loaded()
        value.earned[userID.description] = nil
        value.owned[userID.description] = nil
        await persist(value)
    }

    public func earned(for userID: UserID) async -> [EarnedAchievement] {
        await loaded().earned[userID.description] ?? []
    }

    public func record(_ achievements: [EarnedAchievement], for userID: UserID) async {
        var value = await loaded()
        var current = value.earned[userID.description] ?? []
        let before = current.count
        for achievement in achievements where !current.contains(where: { $0.achievementID == achievement.achievementID }) {
            current.append(achievement)
        }
        guard current.count != before else { return }
        value.earned[userID.description] = current
        await persist(value)
    }

    public func ownedCosmetics(for userID: UserID) async -> Set<CosmeticRef> {
        await Set(loaded().owned[userID.description] ?? [])
    }

    public func grant(_ cosmetics: Set<CosmeticRef>, to userID: UserID) async {
        var value = await loaded()
        let current = Set(value.owned[userID.description] ?? [])
        let merged = current.union(cosmetics)
        guard merged != current else { return }
        value.owned[userID.description] = merged.sorted { $0.description < $1.description }
        await persist(value)
    }
}
