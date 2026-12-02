import Foundation

/// One reward in a person's inventory. A grant is identified by its key, `grant:<rewardID>:<source>`,
/// so the same achievement, completion or milestone can only ever hand the same reward out once.
public struct RewardGrant: Sendable, Codable, Hashable, Identifiable {
    public let grantKey: String
    /// `"<slot>:<item id>"`.
    public let rewardID: String
    /// `RewardSource.key`, or `legacy` for something owned before the inventory existed.
    public let sourceKey: String
    public let grantedAt: Date
    /// Granted while replaying history (a restore, a new device, an upgrade): nothing is announced.
    public let quiet: Bool
    /// When the person saw it in the wardrobe. `nil` and not quiet means it is new.
    public var seenAt: Date?
    /// True once the server confirmed it against its own records (achievement-sourced rewards only).
    public var verified: Bool

    public var id: String {
        grantKey
    }

    public var isNew: Bool {
        seenAt == nil && !quiet
    }

    public init(
        grantKey: String, rewardID: String, sourceKey: String, grantedAt: Date, quiet: Bool = false, seenAt: Date? = nil,
        verified: Bool = false
    ) {
        self.grantKey = grantKey
        self.rewardID = rewardID
        self.sourceKey = sourceKey
        self.grantedAt = grantedAt
        self.quiet = quiet
        self.seenAt = seenAt
        self.verified = verified
    }

    private enum CodingKeys: String, CodingKey {
        case grantKey
        case rewardID
        case sourceKey
        case grantedAt
        case quiet
        case seenAt
        case verified
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        grantKey = try c.decode(String.self, forKey: .grantKey)
        rewardID = try c.decode(String.self, forKey: .rewardID)
        sourceKey = try c.decodeIfPresent(String.self, forKey: .sourceKey) ?? "legacy"
        grantedAt = try c.decodeIfPresent(Date.self, forKey: .grantedAt) ?? Date(timeIntervalSince1970: 0)
        quiet = try c.decodeIfPresent(Bool.self, forKey: .quiet) ?? true
        seenAt = try c.decodeIfPresent(Date.self, forKey: .seenAt)
        verified = try c.decodeIfPresent(Bool.self, forKey: .verified) ?? false
    }
}

/// Everything one person owns from the reward system, as one value. Only ever grows: nothing here
/// removes a grant. All rules live here so the in-memory and on-disk stores behave identically.
public struct RewardInventory: Sendable, Codable, Equatable {
    public var schemaVersion = 1
    /// Keyed by grant key.
    public private(set) var grants: [String: RewardGrant] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case grants
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        grants = try c.decodeIfPresent([String: RewardGrant].self, forKey: .grants) ?? [:]
    }

    public var all: [RewardGrant] {
        grants.values.sorted { ($0.grantedAt, $0.grantKey) < ($1.grantedAt, $1.grantKey) }
    }

    public var ownedRewardIDs: Set<String> {
        Set(grants.values.map(\.rewardID))
    }

    public func owns(_ rewardID: String) -> Bool {
        grants.values.contains { $0.rewardID == rewardID }
    }

    public func grant(forKey key: String) -> RewardGrant? {
        grants[key]
    }

    /// Reward ids that are owned and not yet seen.
    public var newRewardIDs: Set<String> {
        Set(grants.values.filter(\.isNew).map(\.rewardID))
    }

    /// Adds a grant. Returns false, and changes nothing, when that grant key is known or the reward is
    /// already owned through another source (one row per reward, as on the server).
    @discardableResult
    public mutating func record(_ grant: RewardGrant) -> Bool {
        guard grants[grant.grantKey] == nil, !owns(grant.rewardID) else { return false }
        grants[grant.grantKey] = grant
        return true
    }

    /// Marks rewards as seen. Already-seen ones keep their first time.
    public mutating func markSeen(_ rewardIDs: Set<String>, at date: Date) {
        for (key, var grant) in grants where rewardIDs.contains(grant.rewardID) && grant.seenAt == nil {
            grant.seenAt = date
            grants[key] = grant
        }
    }

    public mutating func markVerified(rewardID: String) {
        for (key, var grant) in grants where grant.rewardID == rewardID && !grant.verified {
            grant.verified = true
            grants[key] = grant
        }
    }
}

/// Where one person's inventory is kept. `update` is the only way to change it and runs the change
/// without interleaving, so two grants arriving at once can't overwrite each other.
public protocol RewardInventoryStore: Sendable {
    func inventory(for userID: UserID) async -> RewardInventory
    @discardableResult
    func update<T: Sendable>(for userID: UserID, _ change: @Sendable (inout RewardInventory) -> T) async -> T
}

public enum RewardClaimResult: Sendable, Hashable {
    case granted
    case alreadyGranted
    /// The server checked its own records and could not confirm the source.
    case rejected
}

/// The server's side of rewards. The server only confirms achievement-sourced rewards against its own
/// `user_achievements`; it never takes a client's word for it.
public protocol RewardRemoteSyncing: Sendable {
    func claim(rewardID: String, grantKey: String) async throws -> RewardClaimResult
    /// Reward ids the server holds for the signed-in person.
    func fetchOwned() async throws -> Set<String>
    /// Asks the server to grant the frame or banner a circle achievement gives its members (`claim_circle_member_reward`).
    /// The server checks that the person is a current member of that circle, that the circle holds the achievement and that
    /// they kept at least three days in a qualifying commitment. `rejected` is a normal answer, not an error.
    func claimCircleMemberReward(circleID: CircleID, achievementID: AchievementID) async throws -> RewardClaimResult
}

public extension RewardRemoteSyncing {
    /// A remote that cannot check circle membership never confirms a circle reward.
    func claimCircleMemberReward(circleID _: CircleID, achievementID _: AchievementID) async throws -> RewardClaimResult {
        .rejected
    }
}
