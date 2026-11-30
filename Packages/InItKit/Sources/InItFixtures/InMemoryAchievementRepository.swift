import Foundation
import InItCore

/// In-memory achievements and cosmetic ownership for previews and tests.
public actor InMemoryAchievementRepository: AchievementRepository {
    private var earned: [UserID: [EarnedAchievement]] = [:]
    private var owned: [UserID: Set<CosmeticRef>] = [:]

    public init() {}

    public func earned(for userID: UserID) async -> [EarnedAchievement] {
        earned[userID] ?? []
    }

    public func record(_ achievements: [EarnedAchievement], for userID: UserID) async {
        var current = earned[userID] ?? []
        for achievement in achievements where !current.contains(where: { $0.achievementID == achievement.achievementID }) {
            current.append(achievement)
        }
        earned[userID] = current
    }

    public func ownedCosmetics(for userID: UserID) async -> Set<CosmeticRef> {
        owned[userID] ?? []
    }

    public func grant(_ cosmetics: Set<CosmeticRef>, to userID: UserID) async {
        owned[userID, default: []].formUnion(cosmetics)
    }
}
