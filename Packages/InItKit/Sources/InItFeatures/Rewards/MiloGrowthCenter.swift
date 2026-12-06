import Foundation
import InItCore

public extension AppDependencyValues {
    /// The one grant service, wired to this app's stores. Cheap to create; all state is in the stores.
    var rewardGrants: RewardGrantService {
        RewardGrantService(
            catalog: rewardCatalog, achievements: achievements, inventory: rewardInventory, remote: rewardRemote
        )
    }
}

/// Works out Milo's growth from the achievement ledger, tells the engine when a stage is reached
/// (which is what "Milo's Best Friend" waits for), hands out the growth rewards and lets Milo react.
///
/// Growth is derived, never stored as a counter, and has no input that grows from opening the app or
/// from taps, so calling `refresh` any number of times, in any order, gives the same result.
public struct MiloGrowthCenter: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    /// Growth as the ledger stands, without publishing or granting anything.
    public func current() async -> MiloGrowth {
        let ledger = await dependencies.achievementLedger.ledger(for: dependencies.currentUserID)
        return MiloGrowth.compute(events: ledger.events, unlocks: ledger.unlockList)
    }

    @discardableResult
    public func refresh() async -> MiloGrowth {
        let userID = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let publisher = AchievementEventPublisher(dependencies: dependencies)
        var growth = await current()
        // Publishing a stage can unlock an achievement (a few points), which can in turn reach the next
        // stage. Three passes settle any realistic ledger; the keys make every pass idempotent.
        for _ in 0 ..< 3 {
            let known = await Set(dependencies.achievementLedger.ledger(for: userID).events.map(\.idempotencyKey))
            let events = growth.reachedAt.sorted { $0.key < $1.key }.compactMap { stage, date -> AchievementEvent? in
                let event = AchievementEvent.miloMilestone(.growthStage, value: stage, at: date)
                return known.contains(event.idempotencyKey) ? nil : event
            }
            guard !events.isEmpty else { break }
            await publisher.publish(events)
            growth = await current()
        }

        // Growth rewards. A stage reached long ago (history replayed on a new device) is granted quietly.
        let window = AchievementEventPublisher.celebrationWindow
        let grants = dependencies.rewardGrants
        for number in 2 ... max(2, growth.stage.number) where number <= growth.stage.number {
            let reached = growth.reachedAt[number] ?? now
            let quiet = now.timeIntervalSince(reached) > window
            let fresh = await grants.grant([.growthStage(number)], for: userID, now: now, quiet: quiet)
            guard !quiet, !fresh.isEmpty, let stage = MiloGrowthStage.stage(number: number) else { continue }
            await dependencies.miloReactions.post(.growthStageReached(name: stage.name), key: "growth:\(number)", at: now)
            for grant in fresh {
                if let name = dependencies.rewardCatalog.definition(grant.rewardID)?.name {
                    await dependencies.miloReactions.post(.cosmeticUnlocked(name: name), key: "reward:\(grant.rewardID)", at: now)
                }
            }
        }
        return growth
    }
}
