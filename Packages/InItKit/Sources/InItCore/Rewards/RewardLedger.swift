import Foundation

// What a person has earned toward Milo's outfits, and the outfits themselves.
//
// The ledger only ever grows. A credited day stays credited when the goal behind it is edited,
// finished, archived or deleted, and an outfit, once issued, is never taken back. Whether an outfit
// is due is decided here from the credited days, never from a number a caller passes in: the
// counter a screen shows is a reading of this ledger, not an input to it.

/// An outfit a person earned. There is at most one per track, ever.
public struct CostumeEntitlement: Identifiable, Sendable, Codable, Hashable {
    public let track: CostumeTrackID
    public let outfitID: String
    public let earnedAt: Date
    /// When the person saw the unlock celebration. `nil` means it is still waiting to be shown.
    public var celebratedAt: Date?

    public var id: CostumeTrackID {
        track
    }

    public init(track: CostumeTrackID, outfitID: String, earnedAt: Date, celebratedAt: Date? = nil) {
        self.track = track
        self.outfitID = outfitID
        self.earnedAt = earnedAt
        self.celebratedAt = celebratedAt
    }
}

/// A day count reached on the way to an outfit. Carries no health information: a track and a number.
public struct RewardMilestone: Identifiable, Sendable, Codable, Hashable {
    public let track: CostumeTrackID
    public let days: Int
    public let reachedAt: Date

    public var id: String {
        "\(track.rawValue)|\(days)"
    }

    public init(track: CostumeTrackID, days: Int, reachedAt: Date) {
        self.track = track
        self.days = days
        self.reachedAt = reachedAt
    }
}

/// What crediting days changed.
public struct RewardCredit: Sendable, Hashable {
    public var added: [CostumeTrackID: Set<DayKey>] = [:]
    public var milestones: [RewardMilestone] = []

    public init() {}

    public var isEmpty: Bool {
        added.isEmpty && milestones.isEmpty
    }
}

/// One account's reward state.
public struct RewardAccount: Sendable, Codable, Hashable {
    /// Credited days per track, as sorted day keys.
    public private(set) var days: [String: [String]] = [:]
    public private(set) var entitlements: [CostumeEntitlement] = []
    public private(set) var milestones: [RewardMilestone] = []
    /// Goals whose creation was already celebrated, so restoring or reloading one never repeats it.
    public private(set) var celebratedGoals: [UUID] = []
    /// Set once the outfits worn before outfits became earned have been carried over.
    public private(set) var legacyWardrobeChecked = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case days
        case entitlements
        case milestones
        case celebratedGoals
        case legacyWardrobeChecked
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = try c.decodeIfPresent([String: [String]].self, forKey: .days) ?? [:]
        entitlements = try c.decodeIfPresent([CostumeEntitlement].self, forKey: .entitlements) ?? []
        milestones = try c.decodeIfPresent([RewardMilestone].self, forKey: .milestones) ?? []
        celebratedGoals = try c.decodeIfPresent([UUID].self, forKey: .celebratedGoals) ?? []
        legacyWardrobeChecked = try c.decodeIfPresent(Bool.self, forKey: .legacyWardrobeChecked) ?? false
    }

    public func days(for track: CostumeTrackID) -> Set<DayKey> {
        Set((days[track.rawValue] ?? []).map(DayKey.init(rawValue:)))
    }

    public func dayCount(for track: CostumeTrackID) -> Int {
        days[track.rawValue]?.count ?? 0
    }

    public func entitlement(for track: CostumeTrackID) -> CostumeEntitlement? {
        entitlements.first { $0.track == track }
    }

    /// Outfits earned whose celebration has not been shown yet, oldest first.
    public var uncelebrated: [CostumeEntitlement] {
        entitlements.filter { $0.celebratedAt == nil }.sorted { $0.earnedAt < $1.earnedAt }
    }

    public func hasCelebrated(goal: GoalID) -> Bool {
        celebratedGoals.contains(goal.rawValue)
    }

    // MARK: Changes

    /// Adds days that are not credited yet. A day in the future, or one that is not a day, is
    /// ignored. Returns only what was new, with any milestone the new total reached.
    public mutating func credit(_ incoming: [CostumeTrackID: Set<DayKey>], today: DayKey, now: Date) -> RewardCredit {
        var result = RewardCredit()
        for (track, proposed) in incoming.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let existing = days(for: track)
            let fresh = proposed.filter { $0.isValid && $0 <= today && !existing.contains($0) }
            guard !fresh.isEmpty else { continue }
            let before = existing.count
            let merged = existing.union(fresh)
            days[track.rawValue] = merged.map(\.rawValue).sorted()
            result.added[track] = fresh
            for threshold in ConsistencyEngine.milestones where before < threshold && merged.count >= threshold {
                guard !milestones.contains(where: { $0.track == track && $0.days == threshold }) else { continue }
                let milestone = RewardMilestone(track: track, days: threshold, reachedAt: now)
                milestones.append(milestone)
                result.milestones.append(milestone)
            }
        }
        return result
    }

    /// Issues the outfit for a track when enough days are credited and it has not been issued
    /// before. Returns it only that first time, so a caller can never hand it out twice.
    public mutating func issue(track: CostumeTrackID, outfitID: String, now: Date) -> CostumeEntitlement? {
        guard entitlement(for: track) == nil, dayCount(for: track) >= ConsistencyEngine.requiredDays else { return nil }
        let entitlement = CostumeEntitlement(track: track, outfitID: outfitID, earnedAt: now)
        entitlements.append(entitlement)
        return entitlement
    }

    public mutating func markCelebrated(track: CostumeTrackID, at date: Date) {
        guard let index = entitlements.firstIndex(where: { $0.track == track }), entitlements[index].celebratedAt == nil else { return }
        entitlements[index].celebratedAt = date
    }

    /// Returns true the first time a goal is marked, false ever after.
    public mutating func markCelebrated(goal: GoalID) -> Bool {
        guard !celebratedGoals.contains(goal.rawValue) else { return false }
        celebratedGoals.append(goal.rawValue)
        return true
    }

    /// Returns true the first time, false ever after.
    public mutating func markLegacyWardrobeChecked() -> Bool {
        guard !legacyWardrobeChecked else { return false }
        legacyWardrobeChecked = true
        return true
    }
}

/// Storage shape shared by the on-device and in-memory stores: one account per user id.
public struct RewardBook: Sendable, Codable, Hashable {
    public var schemaVersion = 1
    public var accounts: [String: RewardAccount] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case accounts
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        accounts = try c.decodeIfPresent([String: RewardAccount].self, forKey: .accounts) ?? [:]
    }

    public func account(for user: UserID) -> RewardAccount {
        accounts[user.description] ?? RewardAccount()
    }

    /// Runs a change against one account and stores it only if something changed.
    @discardableResult
    public mutating func update<T>(_ user: UserID, _ change: (inout RewardAccount) -> T) -> T {
        var account = account(for: user)
        let before = account
        let result = change(&account)
        if account != before {
            accounts[user.description] = account
        }
        return result
    }
}

/// Reward state, per account. Local in development; with a backend the same rules run on the
/// server, which is then the only thing that can credit a day or issue an outfit.
public protocol RewardRepository: Sendable {
    func account(for user: UserID) async -> RewardAccount
    /// Idempotent: crediting the same day twice changes nothing.
    @discardableResult
    func credit(_ days: [CostumeTrackID: Set<DayKey>], to user: UserID, today: DayKey, now: Date) async -> RewardCredit
    /// Idempotent: returns the outfit the first time it is due, `nil` before then and ever after.
    func issueEntitlement(track: CostumeTrackID, outfitID: String, to user: UserID, now: Date) async -> CostumeEntitlement?
    func markCelebrated(track: CostumeTrackID, for user: UserID, at date: Date) async
    /// True the first time a goal's creation is marked as celebrated.
    func markCelebrated(goal: GoalID, for user: UserID) async -> Bool
    /// True the first time it is called for an account.
    func markLegacyWardrobeChecked(for user: UserID) async -> Bool
}

// MARK: - Reading the ledger

/// How one outfit stands for one person.
public struct CostumeProgress: Identifiable, Sendable, Hashable {
    public enum Status: String, Sendable {
        case unlocked
        case inProgress
        case locked
    }

    public let track: CostumeTrack
    /// Credited days, never shown past what the outfit takes.
    public let days: Int
    public let required: Int
    public let isUnlocked: Bool
    /// The person has a live goal that counts toward this outfit.
    public let hasActiveGoal: Bool

    public var id: CostumeTrackID {
        track.id
    }

    public var remaining: Int {
        max(0, required - days)
    }

    public var fraction: Double {
        required > 0 ? min(1, Double(days) / Double(required)) : 0
    }

    public var status: Status {
        if isUnlocked {
            return .unlocked
        }
        return days > 0 || hasActiveGoal ? .inProgress : .locked
    }

    /// "18 / 30 consistency days".
    public var countLine: String {
        "\(days) / \(required) consistency days"
    }

    /// "12 more qualifying days to unlock."
    public var remainingLine: String {
        remaining == 1 ? "1 more qualifying day to unlock." : "\(remaining) more qualifying days to unlock."
    }
}

public enum RewardSummary {
    /// Every outfit that is earned through consistency, with where the person stands on each.
    public static func progress(
        account: RewardAccount,
        activeGoals: [Goal],
        owned: Set<CosmeticRef>,
        catalog: CostumeTrackCatalog = .standard
    ) -> [CostumeProgress] {
        let active = Set(activeGoals.filter { !$0.isArchived }.compactMap { catalog.track(for: $0)?.id })
        return catalog.tracks.map { track in
            CostumeProgress(
                track: track,
                days: min(account.dayCount(for: track.id), ConsistencyEngine.requiredDays),
                required: ConsistencyEngine.requiredDays,
                // An outfit carried over from before outfits were earned is owned without an entitlement.
                isUnlocked: account.entitlement(for: track.id) != nil || owned.contains(track.outfit),
                hasActiveGoal: active.contains(track.id)
            )
        }
    }

    /// The outfit to show on Today: among outfits the person is working toward with a live goal,
    /// the one closest to being earned. `nil` when there is none to show.
    public static func next(_ progress: [CostumeProgress]) -> CostumeProgress? {
        progress.filter { !$0.isUnlocked && $0.hasActiveGoal }
            .max { ($0.days, $1.track.name) < ($1.days, $0.track.name) }
    }
}
