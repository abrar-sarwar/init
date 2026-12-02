import Foundation

/// A fact that can earn a reward. Only achievements, consistency, growth milestones, seasonal pickups
/// and campaigns are sources: never screen time, never taps, never a purchase.
public enum RewardGrantEvent: Sendable, Hashable {
    case achievementUnlocked(AchievementID)
    /// An outfit issued for thirty days of consistency on a track.
    case consistencyCompleted(CostumeTrackID)
    /// Milo reached (or passed) this growth stage; every stage up to it is granted.
    case growthStage(Int)
    /// An in-season cosmetic the person chose to keep.
    case seasonalPickup(CosmeticRef)
}

/// The one place that turns events into inventory (ADR 0018).
///
/// - **Idempotent**: a grant is identified by `grant:<rewardID>:<source>`. The same event twice, a
///   replay, two concurrent callers or a relaunch hand out one reward; the inventory store serialises
///   updates and refuses a second row for the same reward.
/// - **Quiet backfill**: history replayed on a new device or after an upgrade is recorded as seen and
///   quiet, so nothing is announced twice.
/// - **Never on a client claim alone** (server-validatable sources): when a backend is wired, an
///   achievement reward the server is able to check is recorded locally only after the server
///   confirms it against its own `user_achievements`. A refusal or an outage leaves it ungranted; the
///   next `grant`/`reconcile` retries. Without a backend (development) the device decides, and the
///   grant is marked unverified.
/// - Wardrobe rewards are mirrored into `AchievementRepository.ownedCosmetics`, so every screen that
///   already reads ownership sees them.
public struct RewardGrantService: Sendable {
    public let catalog: RewardCatalog
    private let achievements: any AchievementRepository
    private let inventory: any RewardInventoryStore
    private let remote: (any RewardRemoteSyncing)?
    private let definitions: [AchievementID: AchievementDefinition]

    public init(
        catalog: RewardCatalog = .standard,
        achievements: any AchievementRepository,
        inventory: any RewardInventoryStore,
        remote: (any RewardRemoteSyncing)? = nil,
        achievementDefinitions: [AchievementDefinition] = AchievementCatalog.definitions
    ) {
        self.catalog = catalog
        self.achievements = achievements
        self.inventory = inventory
        self.remote = remote
        definitions = Dictionary(achievementDefinitions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The rewards an event hands out, from the catalog.
    func rewards(for event: RewardGrantEvent) -> [RewardDefinition] {
        switch event {
        case let .achievementUnlocked(id): catalog.rewards(forAchievement: id)
        case let .consistencyCompleted(track): catalog.rewards(forTrack: track)
        case let .growthStage(stage): (1 ... max(1, stage)).flatMap { catalog.rewards(forGrowthStage: $0) }
        case let .seasonalPickup(ref): catalog.definition(for: ref).map { [$0] } ?? []
        }
    }

    /// Records the rewards for `events`. Returns only the grants that are new, in a stable order.
    /// - Parameter quiet: replayed history; the grants are recorded as already seen.
    @discardableResult
    public func grant(_ events: [RewardGrantEvent], for user: UserID, now: Date, quiet: Bool = false) async -> [RewardGrant] {
        var fresh: [RewardGrant] = []
        var seenKeys: Set<String> = []
        let candidates = events.flatMap { rewards(for: $0) }
        for reward in candidates where seenKeys.insert(reward.grantKey()).inserted {
            if let grant = await record(reward, for: user, now: now, quiet: quiet) {
                fresh.append(grant)
            }
        }
        return fresh.sorted { $0.grantKey < $1.grantKey }
    }

    private func record(_ reward: RewardDefinition, for user: UserID, now: Date, quiet: Bool) async -> RewardGrant? {
        let key = reward.grantKey()
        let existing = await inventory.inventory(for: user)
        if existing.owns(reward.id) {
            // Already owned. Make sure the wardrobe's ownership set agrees (a crash between the two writes).
            if let ref = reward.ref {
                await achievements.grant([ref], to: user)
            }
            return nil
        }
        var verified = false
        if case let .achievement(id) = reward.source, let remote {
            if definitions[id]?.serverEligible == true {
                do {
                    switch try await remote.claim(rewardID: reward.id, grantKey: key) {
                    case .granted, .alreadyGranted: verified = true
                    case .rejected:
                        // The server could not confirm it. Server-checkable rewards are never granted on
                        // the device's word when a backend exists.
                        return nil
                    }
                } catch {
                    // Offline or failing server: not granted yet; retried by the next reconcile.
                    return nil
                }
            } else if let result = try? await remote.claim(rewardID: reward.id, grantKey: key) {
                // Evaluated on the device (not checkable by the server): granted here regardless, and
                // mirrored to the server when it agrees. Never required.
                verified = result != .rejected
            }
        }
        let grant = RewardGrant(
            grantKey: key, rewardID: reward.id, sourceKey: reward.source.key, grantedAt: now,
            quiet: quiet, seenAt: quiet ? now : nil, verified: verified
        )
        let isNew = await inventory.update(for: user) { $0.record(grant) }
        guard isNew else { return nil }
        if let ref = reward.ref {
            await achievements.grant([ref], to: user)
        }
        return grant
    }

    /// Grants the frame or banner a CIRCLE achievement gives the people who took part in it. Never on the device's word
    /// when a backend exists: the server must confirm membership and real contribution days first; a refusal or an
    /// outage leaves it ungranted and the next call (every refresh does this for each unlocked circle achievement) retries.
    /// Without a backend (development) the on-device store decides, and the grant is marked unverified.
    /// - Parameter quiet: replayed history; recorded as already seen.
    @discardableResult
    public func grantCircleMemberRewards(
        achievement: AchievementID, circleID: CircleID, for user: UserID, now: Date, quiet: Bool = false
    ) async -> [RewardGrant] {
        var fresh: [RewardGrant] = []
        for reward in catalog.rewards(forCircleAchievement: achievement) {
            let key = reward.grantKey()
            if await inventory.inventory(for: user).owns(reward.id) {
                continue
            }
            var verified = false
            if let remote {
                do {
                    switch try await remote.claimCircleMemberReward(circleID: circleID, achievementID: achievement) {
                    case .granted, .alreadyGranted: verified = true
                    case .rejected: continue
                    }
                } catch {
                    continue
                }
            }
            let grant = RewardGrant(
                grantKey: key, rewardID: reward.id, sourceKey: reward.source.key, grantedAt: now,
                quiet: quiet, seenAt: quiet ? now : nil, verified: verified
            )
            if await inventory.update(for: user, { $0.record(grant) }) {
                fresh.append(grant)
            }
        }
        return fresh
    }

    /// The frames and banners this person already owns for taking part in a circle achievement. The celebration names
    /// these, not only what this very call granted: a grant made in an earlier pass (the app was closed before the
    /// celebration was shown) must still be told.
    public func ownedCircleMemberRewards(achievement: AchievementID, for user: UserID) async -> [RewardDefinition] {
        let owned = await inventory.inventory(for: user)
        return catalog.rewards(forCircleAchievement: achievement).filter { owned.owns($0.id) }
    }

    /// Replays everything already earned, quietly: unlocks, issued outfits and the growth stage.
    /// Also carries pre-inventory ownership over, so nothing a person owned is lost or announced.
    @discardableResult
    public func reconcile(
        for user: UserID,
        unlocks: [AchievementID],
        tracks: [CostumeTrackID],
        growthStage: Int,
        now: Date
    ) async -> [RewardGrant] {
        await adoptLegacyOwnership(for: user, now: now)
        let events = unlocks.sorted { $0.rawValue < $1.rawValue }.map(RewardGrantEvent.achievementUnlocked)
            + tracks.sorted { $0.rawValue < $1.rawValue }.map(RewardGrantEvent.consistencyCompleted)
            + [RewardGrantEvent.growthStage(growthStage)]
        return await grant(events, for: user, now: now, quiet: true)
    }

    /// True when every reward the earned history implies is in the inventory. A grant that failed (offline, a refusal)
    /// leaves a gap, so this is `false` until a later reconcile fills it: only then is the inventory known complete.
    public func isFullyGranted(for user: UserID, unlocks: [AchievementID], tracks: [CostumeTrackID], growthStage: Int) async -> Bool {
        let events = unlocks.map(RewardGrantEvent.achievementUnlocked) + tracks.map(RewardGrantEvent.consistencyCompleted)
            + [RewardGrantEvent.growthStage(growthStage)]
        let owned = await inventory.inventory(for: user).ownedRewardIDs
        return events.flatMap { rewards(for: $0) }.allSatisfy { owned.contains($0.id) }
    }

    /// Everything in `ownedCosmetics` that predates the inventory becomes a quiet `legacy` grant. The
    /// old ownership set is left untouched.
    public func adoptLegacyOwnership(for user: UserID, now: Date) async {
        let owned = await achievements.ownedCosmetics(for: user)
        let known = await inventory.inventory(for: user).ownedRewardIDs
        for ref in owned.sorted(by: { $0.description < $1.description }) where !known.contains(ref.description) {
            guard catalog.definition(for: ref) != nil else { continue }
            let grant = RewardGrant(
                grantKey: "grant:\(ref.description):legacy", rewardID: ref.description, sourceKey: "legacy",
                grantedAt: now, quiet: true, seenAt: now
            )
            await inventory.update(for: user) { $0.record(grant) }
        }
    }

    /// The person opened these in the wardrobe.
    public func markSeen(_ rewardIDs: Set<String>, for user: UserID, now: Date) async {
        guard !rewardIDs.isEmpty else { return }
        await inventory.update(for: user) { $0.markSeen(rewardIDs, at: now) }
    }

    /// Reward ids that are owned and not yet seen.
    public func newRewardIDs(for user: UserID) async -> Set<String> {
        await inventory.inventory(for: user).newRewardIDs
    }

    public func owned(for user: UserID) async -> Set<String> {
        await inventory.inventory(for: user).ownedRewardIDs
    }
}

/// Remembers, for this run of the app, that the device's reward inventory was brought up to date for a person: a reconcile
/// finished and nothing it implies is missing. Until then an empty or partial inventory (a new device, an outage) says
/// nothing about what the person owns, so nothing may be erased on its account.
public final class RewardInventoryTrust: @unchecked Sendable {
    private let lock = NSLock()
    private var complete: Set<UserID> = []

    public init() {}

    public func markComplete(for user: UserID) {
        lock.withLock { _ = complete.insert(user) }
    }

    public func isComplete(for user: UserID) -> Bool {
        lock.withLock { complete.contains(user) }
    }
}
