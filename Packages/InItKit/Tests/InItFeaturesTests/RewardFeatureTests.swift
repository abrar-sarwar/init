import Foundation
import InItCore
import InItDesignSystem
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

@Suite("Rewards in the app: grants, growth, reactions and the wardrobe")
@MainActor
struct RewardFeatureTests {
    private let now = DevelopmentFixtures.referenceDate

    private func makeDependencies() -> AppDependencies {
        var deps = AppDependencies.preview
        deps.achievementLedger = InMemoryAchievementLedgerStore()
        deps.achievements = InMemoryAchievementRepository()
        deps.rewardInventory = InMemoryRewardInventoryStore()
        return deps
    }

    private func newGoal(_ deps: AppDependencies) async throws -> Goal {
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Stretch", category: .wellness,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: now.addingTimeInterval(-3600)
        )
        try await deps.goals.save(goal)
        return goal
    }

    // MARK: Grants through the publisher

    @Test("An unlock grants its reward once, however often its events are replayed, and marks it New")
    func publisherGrantsOnce() async throws {
        let deps = makeDependencies()
        let goal = try await newGoal(deps)
        _ = try await CommitmentService(dependencies: deps).checkOff(goal)
        let publisher = AchievementEventPublisher(dependencies: deps)
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        await publisher.publish(ledger.events)
        await publisher.publish(ledger.events)
        let inventory = await deps.rewardInventory.inventory(for: deps.currentUserID)
        #expect(inventory.all.filter { $0.rewardID == "hat:crown" }.count == 1)
        #expect(inventory.newRewardIDs.contains("hat:crown"), "a fresh grant is New until it is viewed")
        #expect(await deps.achievements.ownedCosmetics(for: deps.currentUserID).contains(CosmeticRef(.hat, "crown")))
    }

    @Test("History replayed long after it happened is granted quietly: nothing is New and Milo says nothing")
    func historyIsQuiet() async {
        let deps = makeDependencies()
        let long = now.addingTimeInterval(-90 * 86_400)
        let events: [AchievementEvent] = [.commitmentCreated(goalID: GoalID(), at: long)]
            + (0 ..< 8).map { .progressUpdated(
                goalID: GoalID(),
                at: long.addingTimeInterval(Double($0) * 86_400),
                dayKey: DayKey(long.addingTimeInterval(Double($0) * 86_400), calendar: deps.engine.calendar)
            ) }
        await AchievementEventPublisher(dependencies: deps).publish(events)
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.unlock(.sevenDays) != nil)
        let inventory = await deps.rewardInventory.inventory(for: deps.currentUserID)
        #expect(inventory.owns("outfit:astronaut"), "the reward is still granted")
        #expect(inventory.newRewardIDs.isEmpty, "but not announced")
        #expect(await deps.miloReactions.pending.isEmpty)
        #expect(ledger.unseen.isEmpty)
    }

    @Test("A real new unlock makes Milo react once, and replaying it does not repeat the reaction")
    func reactionsAreKeyed() async throws {
        let deps = makeDependencies()
        let goal = try await newGoal(deps)
        _ = try await CommitmentService(dependencies: deps).checkOff(goal)
        let first = await deps.miloReactions.pending
        #expect(first.contains {
            if case .achievementEarned = $0.moment {
                true
            } else {
                false
            }
        })
        let keys = first.map(\.key)
        #expect(Set(keys).count == keys.count)
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        await AchievementEventPublisher(dependencies: deps).publish(ledger.events)
        #expect(await deps.miloReactions.pending.map(\.key) == keys, "nothing new was said")
    }

    @Test("The feed never holds more than a few reactions and drops repeats of the same event")
    func feedBounds() async {
        let feed = MiloReactionFeed()
        for index in 0 ..< 20 {
            await feed.post(.progressMilestone(percent: 50), key: "k\(index)", at: now)
            await feed.post(.progressMilestone(percent: 50), key: "k\(index)", at: now)
        }
        #expect(await feed.pending.count == 4)
        #expect(await feed.take()?.key == "k16", "oldest of the newest four")
        #expect(await feed.post(.welcomeBack, key: "k19", at: now) == false)
    }

    // MARK: Growth

    private func completions(_ count: Int, into deps: AppDependencies, from start: Date) async {
        let calendar = deps.engine.calendar
        let events = (0 ..< count).map { index -> AchievementEvent in
            let date = start.addingTimeInterval(Double(index) * 86_400)
            return .commitmentCompleted(
                goalID: GoalID(), periodKey: "p\(index)", at: date, dayKey: DayKey(date, calendar: calendar),
                scheduledDaily: true, beforeNineAM: false
            )
        }
        await AchievementEventPublisher(dependencies: deps).publish(events)
    }

    @Test("Real days grow Milo to the Sapling stage, which unlocks Milo's Best Friend and the growth rewards, once")
    func growthUnlocksBestFriend() async {
        let deps = makeDependencies()
        await completions(110, into: deps, from: now.addingTimeInterval(-110 * 86_400))
        let center = MiloGrowthCenter(dependencies: deps)
        let growth = await center.refresh()
        #expect(growth.stage.number >= MiloGrowthStage.bestFriend)
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.unlock(.milosBestFriend) != nil)
        let owned = await deps.rewardInventory.inventory(for: deps.currentUserID).ownedRewardIDs
        #expect(owned.isSuperset(of: [
            "expression:relaxed",
            "profileframe:leaf",
            "profilebanner:meadow",
            "decoration:lanterns",
            "accessory:charm"
        ]))
        let again = await center.refresh()
        #expect(again == growth, "refreshing never changes the answer")
        #expect(await deps.rewardInventory.inventory(for: deps.currentUserID).all.count == owned.count)
    }

    @Test("Growth never goes down when the person goes quiet: the same ledger is the same Milo")
    func noDecayInTheApp() async {
        let deps = makeDependencies()
        await completions(30, into: deps, from: now.addingTimeInterval(-400 * 86_400))
        let center = MiloGrowthCenter(dependencies: deps)
        let before = await center.refresh()
        #expect(before.points > 0)
        // A year of nothing: no event, no change, no penalty. (There is no clock in the computation.)
        #expect(await center.current() == before)
        #expect(await center.refresh() == before)
    }

    @Test("Opening the app many times adds nothing: growth only comes from distinct completed things")
    func tapsDoNotFarm() async {
        let deps = makeDependencies()
        await completions(5, into: deps, from: now.addingTimeInterval(-10 * 86_400))
        let center = MiloGrowthCenter(dependencies: deps)
        let first = await center.refresh()
        for _ in 0 ..< 25 {
            _ = await center.refresh()
            _ = await AchievementCenter(dependencies: deps).refresh()
        }
        // History from the preview fixtures may add real, distinct points on the first refresh; after that nothing moves.
        let settled = await center.current()
        #expect(settled.points >= first.points)
        #expect(await center.refresh() == settled)
        #expect(await center.refresh().points == settled.points)
    }

    // MARK: Returning

    @Test("Coming back after a break is welcomed without a word about the break")
    func welcomeBack() async {
        var deps = makeDependencies()
        deps.goals = InMemoryGoalRepository()
        let longAgo = now.addingTimeInterval(-9 * 86_400)
        await AchievementEventPublisher(dependencies: deps).publish([
            .progressUpdated(goalID: GoalID(), at: longAgo, dayKey: DayKey(longAgo, calendar: deps.engine.calendar)),
        ])
        await AchievementCenter(dependencies: deps).refresh()
        let welcome = await deps.miloReactions.pending.first { $0.moment == .welcomeBack }
        #expect(welcome != nil)
        let line = welcome?.reaction.line ?? ""
        #expect(!line.contains("9") && !line.lowercased().contains("day"))
    }

    @Test("An open commitment with a reminder within the hour gets a calm heads-up, once")
    func upcomingCommitment() async throws {
        var deps = makeDependencies()
        deps.goals = InMemoryGoalRepository()
        let calendar = deps.engine.calendar
        let soon = now.addingTimeInterval(25 * 60)
        let parts = calendar.dateComponents([.hour, .minute], from: soon)
        let goal = Goal(
            ownerID: deps.currentUserID, title: "Guitar", category: .music,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: now.addingTimeInterval(-86_400 * 3),
            schedule: GoalSchedule(reminders: [ReminderTime(hour: parts.hour ?? 9, minute: parts.minute ?? 0)])
        )
        try await deps.goals.save(goal)
        await AchievementCenter(dependencies: deps).refresh()
        await AchievementCenter(dependencies: deps).refresh()
        let upcoming = await deps.miloReactions.pending.filter {
            if case .upcomingCommitment = $0.moment {
                true
            } else {
                false
            }
        }
        #expect(upcoming.count == 1, "once, however many times it is checked")
        #expect(upcoming.first?.reaction.line?.contains("Guitar") == true)
        #expect(upcoming.first?.reaction.haptic == nil)
    }

    // MARK: Wardrobe

    @Test("Wardrobe entries are owned, locked, New or equipped, and a locked one explains itself")
    func wardrobeStates() async throws {
        let deps = makeDependencies()
        let goal = try await newGoal(deps)
        _ = try await CommitmentService(dependencies: deps).checkOff(goal)
        let look = MiloLookModel(dependencies: deps)
        let model = WardrobeViewModel(dependencies: deps, look: look)
        await model.load()
        let hats = model.entries(in: .hat)
        let crown = try #require(hats.first { $0.item.id == "crown" })
        #expect(crown.state == .owned && crown.isNew, "owned and not opened: New")
        let laurel = try #require(hats.first { $0.item.id == "laurel" })
        guard case let .locked(requirement) = laurel.state else {
            Issue.record("a hat for 100 completions starts locked")
            return
        }
        #expect(requirement.contains("Century Club") && !laurel.isNew)
        #expect(laurel.reward?.rarity == .rare)
        let beanie = try #require(hats.first { $0.item.id == "beanie" })
        #expect(beanie.state == .owned && !beanie.isNew, "a free item is never New")

        // A locked item previews on Milo without equipping and says what it takes.
        model.select(laurel)
        #expect(model.draft.hatID == "none")
        #expect(model.notice?.contains("Century Club") == true)
        #expect(model.comment.contains("earned, never bought"))
        #expect(model.previewStyle.hat == .laurel, "the locked reward is shown on Milo")

        // Wearing a New item opens it; leaving the category opens the rest.
        model.select(crown)
        #expect(model.isSelected(crown.item))
        #expect(model.entries(in: .hat).first { $0.item.id == "crown" }?.isNew == false)
        #expect(await model.save())
        await model.markViewed(slot: .hat)
        #expect(await !(deps.rewardGrants.newRewardIDs(for: deps.currentUserID)).contains("hat:crown"))
        #expect(await deps.rewardGrants.owned(for: deps.currentUserID).contains("hat:crown"), "viewing never removes ownership")
    }

    @Test("The equipped look survives a relaunch: a new look model over the same profile wears the same item")
    func equippedPersists() async throws {
        let deps = makeDependencies()
        let goal = try await newGoal(deps)
        _ = try await CommitmentService(dependencies: deps).checkOff(goal)
        let model = WardrobeViewModel(dependencies: deps, look: MiloLookModel(dependencies: deps))
        await model.load()
        try model.select(#require(model.entries(in: .hat).first { $0.item.id == "crown" }))
        #expect(await model.save())
        let relaunched = MiloLookModel(dependencies: deps)
        await relaunched.load()
        #expect(relaunched.appearance.hatID == "crown")
        let again = WardrobeViewModel(dependencies: deps, look: relaunched)
        await again.load()
        #expect(try again.isSelected(#require(again.entries(in: .hat).first { $0.item.id == "crown" }.map(\.item))))
    }

    @Test("Profile frames and banners are listed with their requirement and owned state")
    func profileEntries() async {
        let deps = makeDependencies()
        let model = WardrobeViewModel(dependencies: deps, look: MiloLookModel(dependencies: deps))
        await model.load()
        let entries = model.profileEntries
        #expect(entries.count == 4 && entries.allSatisfy { !$0.isOwned && !$0.reward.requirement.isEmpty })
        await completions(110, into: deps, from: now.addingTimeInterval(-110 * 86_400))
        await MiloGrowthCenter(dependencies: deps).refresh()
        await model.load()
        #expect(model.profileEntries.first { $0.reward.id == "profileframe:leaf" }?.isOwned == true)
        #expect(model.profileEntries.first { $0.reward.id == "profilebanner:grove" }?.isOwned == false)
    }

    @Test("Everything owned before the inventory existed is still owned, still equippable, and not New")
    func legacyOwnershipSurvives() async throws {
        var deps = makeDependencies()
        let owned: Set<CosmeticRef> = [CosmeticRef(.outfit, "gym"), CosmeticRef(.hat, "party")]
        await deps.achievements.grant(owned, to: deps.currentUserID)
        deps.rewardInventory = InMemoryRewardInventoryStore()
        let model = WardrobeViewModel(dependencies: deps, look: MiloLookModel(dependencies: deps))
        await model.load()
        for ref in owned {
            let entry = try #require(model.entries(in: ref.slot).first { $0.item.id == ref.id })
            #expect(entry.state == .owned && !entry.isNew)
        }
        #expect(await deps.rewardInventory.inventory(for: deps.currentUserID).ownedRewardIDs.isSuperset(of: owned.map(\.description)))
        #expect(await deps.achievements.ownedCosmetics(for: deps.currentUserID).isSuperset(of: owned), "nothing owned was lost")
    }

    @Test("Costume tracks still issue their outfit, and the outfit lands in the reward inventory")
    func costumeTracksStillWork() async {
        let deps = makeDependencies()
        let grants = deps.rewardGrants
        let fresh = await grants.grant([.consistencyCompleted(.scholar)], for: deps.currentUserID, now: now)
        #expect(fresh.map(\.rewardID) == ["outfit:scholar"])
        let model = WardrobeViewModel(dependencies: deps, look: MiloLookModel(dependencies: deps))
        await model.load()
        #expect(model.entries(in: .outfit).first { $0.item.id == "scholar" }?.state == .owned)
        #expect(model.entries(in: .outfit).first { $0.item.id == "chef" }?.state.isSelectable == false)
    }
}
