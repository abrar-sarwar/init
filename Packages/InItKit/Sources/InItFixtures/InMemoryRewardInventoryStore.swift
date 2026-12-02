import Foundation
import InItCore

/// Reward inventories held in memory, for previews and tests.
public actor InMemoryRewardInventoryStore: RewardInventoryStore {
    private var inventories: [UserID: RewardInventory] = [:]

    public init() {}

    public func inventory(for userID: UserID) async -> RewardInventory {
        inventories[userID] ?? RewardInventory()
    }

    @discardableResult
    public func update<T: Sendable>(for userID: UserID, _ change: @Sendable (inout RewardInventory) -> T) async -> T {
        var inventory = inventories[userID] ?? RewardInventory()
        let result = change(&inventory)
        inventories[userID] = inventory
        return result
    }
}

/// A stand-in server for tests and previews. It confirms an achievement-sourced reward only for
/// achievements it has been told the person holds, as the real `claim_reward` does, and can be told to fail.
public actor FakeRewardRemote: RewardRemoteSyncing {
    public private(set) var claims: [String] = []
    private var heldAchievements: Set<String>
    private var owned: Set<String> = []
    private var failuresRemaining: Int
    private var circleMemberships: Set<String> = []
    public private(set) var circleClaims: [String] = []

    public init(holding achievements: Set<String> = [], failFirst failures: Int = 0) {
        heldAchievements = achievements
        failuresRemaining = failures
    }

    public func hold(_ achievementID: String) {
        heldAchievements.insert(achievementID)
    }

    public func claim(rewardID: String, grantKey: String) async throws -> RewardClaimResult {
        claims.append(grantKey)
        if failuresRemaining > 0 {
            failuresRemaining -= 1
            throw URLError(.notConnectedToInternet)
        }
        // grant:<slot>:<id>:achievement:<achievement id>
        let parts = grantKey.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        // A circle achievement is never confirmed through this door, as on the server.
        guard parts.count >= 5, parts[3] == "achievement", !parts[4].hasPrefix("circle-"), heldAchievements.contains(parts[4])
        else { return .rejected }
        return owned.insert(rewardID).inserted ? .granted : .alreadyGranted
    }

    /// The server would find this person a current member of `circleID` with real days toward `achievementID`.
    public func takePart(circleID: CircleID, achievementID: String) {
        circleMemberships.insert("\(circleID)|\(achievementID)")
    }

    public func claimCircleMemberReward(circleID: CircleID, achievementID: AchievementID) async throws -> RewardClaimResult {
        circleClaims.append("\(circleID)|\(achievementID.rawValue)")
        if failuresRemaining > 0 {
            failuresRemaining -= 1
            throw URLError(.notConnectedToInternet)
        }
        guard circleMemberships.contains("\(circleID)|\(achievementID.rawValue)") else { return .rejected }
        return owned.insert("circle:\(achievementID.rawValue)").inserted ? .granted : .alreadyGranted
    }

    public func fetchOwned() async throws -> Set<String> {
        owned
    }
}
