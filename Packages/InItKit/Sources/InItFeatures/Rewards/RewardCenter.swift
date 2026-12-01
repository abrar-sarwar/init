import Foundation
import InItCore

/// Works out which consistency days the signed-in person has earned from their own goals and
/// progress, credits them, and hands out any outfit that has become due. Safe to call often:
/// crediting, issuing and granting are all idempotent.
///
/// Days are read off the same goals and entries every other screen shows, so there is no second
/// counter that could drift from them.
///
/// ⚠️ In development the device decides. With a backend the same rules run server-side and this
/// becomes a read of the result.
public struct RewardCenter: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public struct Summary: Sendable {
        /// Every outfit earned through consistency, with where the person stands on each.
        public let progress: [CostumeProgress]
        /// The outfit to show on Today, if the person is working toward one.
        public let next: CostumeProgress?
        /// Outfits earned whose celebration has not been shown yet, oldest first.
        public let pendingCelebrations: [CostumeEntitlement]
        /// Day counts reached by this refresh.
        public let newMilestones: [RewardMilestone]

        public func progress(for track: CostumeTrackID) -> CostumeProgress? {
            progress.first { $0.track.id == track }
        }
    }

    private var me: UserID {
        dependencies.currentUserID
    }

    /// Credits anything newly earned and returns where things stand.
    @discardableResult
    public func refresh() async -> Summary {
        let now = dependencies.dateProvider.now()
        let calendar = dependencies.engine.calendar
        await carryOverLegacyWardrobe()
        // Weigh-ins, meals and water the person logged count for the goals they belong to.
        await HealthGoalSync(dependencies: dependencies).sync()
        let active = await (try? dependencies.goals.goals(ownedBy: me)) ?? []
        var all = active
        if let maintenance = dependencies.goalMaintenance {
            let archived = await maintenance.archivedGoals(ownedBy: me)
            all += archived.filter { old in !active.contains { $0.id == old.id } }
        }
        var entries: [GoalID: [ProgressEntry]] = [:]
        for goal in all {
            entries[goal.id] = await (try? dependencies.goals.entries(for: goal.id)) ?? []
        }
        let days = ConsistencyEngine.qualifyingDays(
            goals: all,
            entries: entries,
            catalog: dependencies.costumes,
            calendar: calendar,
            now: now
        )
        let credit = await dependencies.rewards.credit(days, to: me, today: DayKey(now, calendar: calendar), now: now)
        var account = await dependencies.rewards.account(for: me)
        let owned = await dependencies.achievements.ownedCosmetics(for: me)
        for track in dependencies.costumes.tracks
            where account.entitlement(for: track.id) == nil && account.dayCount(for: track.id) >= ConsistencyEngine.requiredDays
            && !owned.contains(CosmeticRef(.outfit, track.outfitID)) {
            // The store decides whether it is due; asking twice returns nothing the second time.
            _ = await dependencies.rewards.issueEntitlement(track: track.id, outfitID: track.outfitID, to: me, now: now)
        }
        account = await dependencies.rewards.account(for: me)
        return await summary(account: account, activeGoals: active, milestones: credit.milestones)
    }

    /// Where things stand, without crediting anything.
    public func current() async -> Summary {
        let active = await (try? dependencies.goals.goals(ownedBy: me)) ?? []
        return await summary(account: dependencies.rewards.account(for: me), activeGoals: active, milestones: [])
    }

    private func summary(account: RewardAccount, activeGoals: [Goal], milestones: [RewardMilestone]) async -> Summary {
        // Reconcile ownership for everything earned, not only what is new: if an earlier run issued
        // an outfit but stopped before the grant, this run completes it. Granting is idempotent.
        let earned = Set(account.entitlements.map { CosmeticRef(.outfit, $0.outfitID) })
        if !earned.isEmpty {
            await dependencies.achievements.grant(earned, to: me)
            // Into the reward inventory too. An outfit whose celebration is still waiting is announced
            // (shows as New in the wardrobe); one already celebrated is recorded quietly.
            let now = dependencies.dateProvider.now()
            let grants = dependencies.rewardGrants
            await grants.grant(
                account.entitlements.filter { $0.celebratedAt == nil }.map { .consistencyCompleted($0.track) }, for: me, now: now
            )
            await grants.grant(
                account.entitlements.filter { $0.celebratedAt != nil }.map { .consistencyCompleted($0.track) }, for: me, now: now,
                quiet: true
            )
        }
        let owned = await dependencies.achievements.ownedCosmetics(for: me)
        let progress = RewardSummary.progress(account: account, activeGoals: activeGoals, owned: owned, catalog: dependencies.costumes)
        return Summary(
            progress: progress,
            next: RewardSummary.next(progress),
            pendingCelebrations: account.uncelebrated,
            newMilestones: milestones
        )
    }

    /// The outfit a goal counts toward and how far along it is. `nil` when no outfit is tied to it.
    public func progress(for goal: Goal) async -> CostumeProgress? {
        guard let track = dependencies.costumes.track(for: goal) else { return nil }
        return await current().progress(for: track.id)
    }

    /// True the first time it is asked about a goal, false ever after: a goal's creation is
    /// celebrated once, never again when it is reloaded, restored or edited.
    public func claimCreationCelebration(for goal: Goal) async -> Bool {
        await dependencies.rewards.markCelebrated(goal: goal.id, for: me)
    }

    /// Records that the person has seen an outfit's unlock celebration.
    public func markCelebrated(_ entitlement: CostumeEntitlement) async {
        await dependencies.rewards.markCelebrated(track: entitlement.track, for: me, at: dependencies.dateProvider.now())
    }

    /// Outfits that used to be free and are now earned stay with anyone already wearing one.
    /// Runs once per account, and only once the profile could actually be read.
    public func carryOverLegacyWardrobe() async {
        guard await !dependencies.rewards.account(for: me).legacyWardrobeChecked,
              let profile = try? await dependencies.profiles.profile(for: me) else { return }
        var kept: Set<CosmeticRef> = []
        let formerlyFree: Set<String> = ["gym", "scholar", "sleepy", "explorer", "chef"]
        if let outfit = profile.miloAppearance?.outfitID, formerlyFree.contains(outfit) {
            kept.insert(CosmeticRef(.outfit, outfit))
        }
        if !kept.isEmpty {
            await dependencies.achievements.grant(kept, to: me)
        }
        _ = await dependencies.rewards.markLegacyWardrobeChecked(for: me)
    }
}
