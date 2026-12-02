import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("Reward catalog")
struct RewardCatalogTests {
    let catalog = RewardCatalog.standard
    let cosmetics = CosmeticCatalog.standard

    @Test("Reward ids are unique and each is `slot:item`")
    func uniqueIDs() {
        let ids = catalog.definitions.map(\.id)
        #expect(Set(ids).count == ids.count)
        for definition in catalog.definitions {
            #expect(definition.id == "\(definition.kind.slotName):\(definition.itemID)")
            #expect(definition.id.range(of: #"^[a-z]+:[a-z0-9-]+$"#, options: .regularExpression) != nil, "\(definition.id)")
        }
    }

    @Test("The First Leaf is a local-only reward: in the wardrobe catalog, not in the reward catalog or the server seed")
    func firstLeafIsLocalOnly() {
        #expect(RewardCatalog.localOnlySlots == [.headLeaf])
        #expect(cosmetics.item(.headLeaf, "firstLeaf") != nil)
        #expect(catalog.definition(for: FirstLeaf.reward) == nil)
        #expect(!catalog.definitions.contains { $0.kind == .wardrobe(.headLeaf) })
        #expect(AchievementCatalog.definition(.firstLeaf) == nil, "no rule evaluates it and the server has no row for it")
    }

    @Test("Every earnable cosmetic has a reward, and every wardrobe reward is a real catalog item")
    func cosmeticsAndRewardsAgree() {
        for item in cosmetics.items where !item.isDefault && item.unlock != .free && !RewardCatalog.localOnlySlots.contains(item.slot) {
            #expect(catalog.definition(for: item.ref) != nil, "\(item.ref) has no reward definition")
        }
        for definition in catalog.definitions {
            if let ref = definition.ref {
                #expect(cosmetics.item(ref.slot, ref.id) != nil, "\(definition.id) is not in the cosmetic catalog")
            }
        }
        // Existing outfits, costume tracks and their ids are all still there.
        for id in CosmeticCatalog.namedOutfitIDs {
            #expect(cosmetics.item(.outfit, id) != nil, "\(id) outfit survives")
        }
        for track in CostumeTrackCatalog.standard.tracks {
            #expect(catalog.rewards(forTrack: track.id).contains { $0.itemID == track.outfitID }, "\(track.id) still earns its outfit")
        }
    }

    @Test("Every achievement rewardID resolves, and every rare or better achievement has a reward")
    func achievementRewards() {
        for definition in AchievementCatalog.definitions {
            if let rewardID = definition.rewardID {
                let reward = catalog.definition(rewardID)
                #expect(reward != nil, "\(definition.id) points at \(rewardID), which does not exist")
                #expect(reward?.source == .achievement(definition.id), "\(rewardID) is sourced from \(definition.id)")
            }
            if definition.rarity >= .rare {
                #expect(definition.rewardID != nil, "\(definition.id) is \(definition.rarity.title) and has no reward")
            }
        }
    }

    @Test("Every reward has preview copy and a requirement, and says nothing about money")
    func copyExists() {
        for definition in catalog.definitions {
            #expect(!definition.previewCopy.isEmpty, "\(definition.id) has no preview copy")
            #expect(!definition.requirement.isEmpty, "\(definition.id) has no unlock requirement text")
            let text = (definition.previewCopy + definition.requirement).lowercased()
            for word in ["buy", "purchase", "price", "$", "pay "] {
                #expect(!text.contains(word), "\(definition.id) mentions \(word)")
            }
        }
    }

    @Test("Rewards cover every kind: outfits, hats, shoes, accessories, faces, backdrops, decorations and profile items")
    func coversKinds() {
        let kinds = Set(catalog.definitions.map(\.kind))
        for slot in [CosmeticSlot.outfit, .hat, .shoes, .accessory, .expression, .background, .decoration] {
            #expect(kinds.contains(.wardrobe(slot)), "\(slot)")
        }
        #expect(kinds.contains(.profileFrame) && kinds.contains(.profileBanner))
        #expect(catalog.definitions.contains {
            if case .seasonal = $0.source {
                true
            } else {
                false
            }
        }, "seasonal collectibles")
        #expect(catalog.definitions.contains {
            if case .milestone = $0.source {
                true
            } else {
                false
            }
        }, "growth milestones")
    }

    @Test("Source keys never carry free text and cannot collide across sources")
    func sourceKeys() {
        let keys = catalog.definitions.map { $0.grantKey() }
        #expect(Set(keys).count == keys.count)
        for definition in catalog.definitions {
            #expect(!definition.source.reference.isEmpty && definition.source.reference.count <= 64)
            #expect(!definition.source.reference.contains(" "))
        }
    }
}

@Suite("Reward grants")
struct RewardGrantTests {
    let user = UserID()
    let now = Date(timeIntervalSince1970: 1_796_288_400)

    private func service(
        remote: (any RewardRemoteSyncing)? = nil,
        achievements: InMemoryAchievementRepository = InMemoryAchievementRepository(),
        inventory: InMemoryRewardInventoryStore = InMemoryRewardInventoryStore()
    ) -> (RewardGrantService, InMemoryAchievementRepository, InMemoryRewardInventoryStore) {
        (RewardGrantService(achievements: achievements, inventory: inventory, remote: remote), achievements, inventory)
    }

    @Test("An unlock hands out its reward once, however many times the event arrives")
    func idempotent() async {
        let (grants, achievements, inventory) = service()
        let first = await grants.grant([.achievementUnlocked(.firstCommitment)], for: user, now: now)
        #expect(first.map(\.rewardID) == ["hat:crown"])
        #expect(first.first?.grantKey == "grant:hat:crown:achievement:first-commitment")
        let again = await grants.grant(
            [.achievementUnlocked(.firstCommitment), .achievementUnlocked(.firstCommitment)],
            for: user,
            now: now
        )
        #expect(again.isEmpty, "a duplicate event grants nothing")
        #expect(await inventory.inventory(for: user).all.count == 1)
        #expect(await achievements.ownedCosmetics(for: user).contains(CosmeticRef(.hat, "crown")), "the wardrobe sees it")
    }

    @Test("Concurrent callers produce exactly one grant")
    func concurrent() async {
        let (grants, _, inventory) = service()
        let results = await withTaskGroup(of: Int.self) { group in
            for _ in 0 ..< 24 {
                group.addTask {
                    await grants.grant([.achievementUnlocked(.sevenDays), .achievementUnlocked(.firstChallenge)], for: user, now: now).count
                }
            }
            var total = 0
            for await count in group {
                total += count
            }
            return total
        }
        #expect(results == 2, "two rewards, each handed out once across 24 racing callers")
        #expect(await inventory.inventory(for: user).all.count == 2)
    }

    @Test("Replayed history is recorded quietly: nothing is new")
    func quietBackfill() async {
        let (grants, _, inventory) = service()
        let fresh = await grants.reconcile(
            for: user, unlocks: [.firstCommitment, .sevenDays, .centuryClub], tracks: [.gym], growthStage: 4, now: now
        )
        #expect(fresh.count >= 5)
        #expect(fresh.allSatisfy { $0.quiet && $0.seenAt != nil && !$0.isNew })
        #expect(await inventory.inventory(for: user).newRewardIDs.isEmpty)
        #expect(await grants.reconcile(for: user, unlocks: [.firstCommitment], tracks: [], growthStage: 1, now: now).isEmpty)
    }

    @Test("A new unlock is New until it is viewed, then it is not")
    func newUntilViewed() async {
        let (grants, _, _) = service()
        await grants.grant([.achievementUnlocked(.firstFocusSession)], for: user, now: now)
        #expect(await grants.newRewardIDs(for: user) == ["hat:party"])
        await grants.markSeen(["hat:party"], for: user, now: now.addingTimeInterval(60))
        #expect(await grants.newRewardIDs(for: user).isEmpty)
        #expect(await grants.owned(for: user).contains("hat:party"), "viewing never removes ownership")
    }

    @Test("Growth stages hand out every reward up to the stage, and only once")
    func growthRewards() async {
        let (grants, _, _) = service()
        let atFour = await grants.grant([.growthStage(4)], for: user, now: now)
        let ids = Set(atFour.map(\.rewardID))
        #expect(ids.isSuperset(of: ["expression:relaxed", "profileframe:leaf", "profilebanner:meadow", "decoration:lanterns"]))
        #expect(!ids.contains("profileframe:bloom"), "stage five is not reached yet")
        #expect(await grants.grant([.growthStage(4)], for: user, now: now).isEmpty)
        #expect(await grants.grant([.growthStage(5)], for: user, now: now).map(\.rewardID) == ["profileframe:bloom"])
    }

    @Test("Consistency outfits are granted through the same service")
    func consistency() async {
        let (grants, achievements, _) = service()
        let fresh = await grants.grant([.consistencyCompleted(.gym)], for: user, now: now)
        #expect(fresh.map(\.rewardID) == ["outfit:gym"])
        #expect(await achievements.ownedCosmetics(for: user).contains(CosmeticRef(.outfit, "gym")))
    }

    @Test("Things owned before the inventory existed are carried over quietly and nothing is lost")
    func migratesLegacyOwnership() async {
        let achievements = InMemoryAchievementRepository()
        let legacy: Set<CosmeticRef> = [CosmeticRef(.hat, "crown"), CosmeticRef(.outfit, "gym"), CosmeticRef(.decoration, "blossoms")]
        await achievements.grant(legacy, to: user)
        let (grants, _, inventory) = service(achievements: achievements)
        await grants.adoptLegacyOwnership(for: user, now: now)
        let stored = await inventory.inventory(for: user)
        #expect(stored.ownedRewardIDs == Set(legacy.map(\.description)))
        #expect(stored.all.allSatisfy { $0.sourceKey == "legacy" && $0.quiet && !$0.isNew })
        #expect(await achievements.ownedCosmetics(for: user) == legacy, "the old ownership set is untouched")
        await grants.adoptLegacyOwnership(for: user, now: now)
        #expect(await inventory.inventory(for: user).all.count == 3, "adopting twice adds nothing")
        // The real source arriving later does not duplicate the item.
        #expect(await grants.grant([.achievementUnlocked(.firstCommitment)], for: user, now: now).isEmpty)
    }

    @Test("An old inventory file with missing fields still decodes")
    func decodesOldShapes() throws {
        let json = #"{"grants":{"grant:hat:crown:legacy":{"grantKey":"grant:hat:crown:legacy","rewardID":"hat:crown"}}}"#
        let inventory = try JSONDecoder().decode(RewardInventory.self, from: Data(json.utf8))
        #expect(inventory.owns("hat:crown"))
        #expect(inventory.all.first?.quiet == true, "an unknown history is never announced")
        #expect(try JSONDecoder().decode(RewardInventory.self, from: Data("{}".utf8)).all.isEmpty)
        let round = try JSONEncoder().encode(inventory)
        #expect(try JSONDecoder().decode(RewardInventory.self, from: round) == inventory)
    }

    @Test("A server-checkable reward is never granted on the device's word when a backend exists")
    func serverEligibleNeedsServer() async {
        // "first-circle" is client-evaluated; "day-one-crew" is server-eligible (circle facts).
        #expect(AchievementCatalog.definition(.dayOneCrew)?.serverEligible == true)
        let rejecting = FakeRewardRemote(holding: [])
        let (grants, achievements, inventory) = service(remote: rejecting)
        let denied = await grants.grant([.achievementUnlocked(.dayOneCrew)], for: user, now: now)
        #expect(denied.isEmpty, "the server holds no such unlock, so nothing is granted")
        #expect(await inventory.inventory(for: user).all.isEmpty)
        #expect(await achievements.ownedCosmetics(for: user).isEmpty)

        let confirming = FakeRewardRemote(holding: ["day-one-crew"])
        let (second, _, store) = service(remote: confirming)
        let granted = await second.grant([.achievementUnlocked(.dayOneCrew)], for: user, now: now)
        #expect(granted.map(\.rewardID) == ["decoration:fireflies"] && granted.first?.verified == true)
        #expect(await store.inventory(for: user).all.count == 1)
    }

    @Test("A server outage leaves a server-checkable reward ungranted, and a later retry grants it")
    func outageThenRetry() async {
        let remote = FakeRewardRemote(holding: ["pod-power"], failFirst: 2)
        let (grants, _, _) = service(remote: remote)
        #expect(await grants.grant([.achievementUnlocked(.podPower)], for: user, now: now).isEmpty)
        #expect(await grants.grant([.achievementUnlocked(.podPower)], for: user, now: now).map(\.rewardID) == [
            "accessory:podpin",
            "profilebanner:podpower"
        ])
    }

    @Test("A device-evaluated reward is granted offline, and the server being down does not block it")
    func deviceRewardIgnoresOutage() async {
        let remote = FakeRewardRemote(holding: [], failFirst: 5)
        let (grants, _, _) = service(remote: remote)
        let fresh = await grants.grant([.achievementUnlocked(.firstCommitment)], for: user, now: now)
        #expect(fresh.map(\.rewardID) == ["hat:crown"])
    }

    @Test("Nothing but achievements, consistency, growth and seasons can grant: there is no tap or time source")
    func noSpamSources() {
        for definition in RewardCatalog.standard.definitions {
            switch definition.source {
            case .achievement, .circleAchievement, .consistency, .milestone, .seasonal, .campaign: break
            }
        }
        // The event type has exactly the four honest sources.
        let events: [RewardGrantEvent] = [
            .achievementUnlocked(.firstGoal),
            .consistencyCompleted(.gym),
            .growthStage(2),
            .seasonalPickup(CosmeticRef(.decoration, "snow"))
        ]
        #expect(events.count == 4)
    }
}

@Suite("Milo growth")
struct MiloGrowthTests {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static let start = AchievementSeason.utc(2026, 12, 10).addingTimeInterval(12 * 3600)

    static func completion(_ goal: Int, period: String, dayOffset: Int) -> AchievementEvent {
        let date = start.addingTimeInterval(Double(dayOffset) * 86_400)
        return .commitmentCompleted(
            goalID: GoalID(AchievementEngineTests.uuid(goal)), periodKey: period, at: date,
            dayKey: DayKey(date, calendar: utc), scheduledDaily: true, beforeNineAM: false
        )
    }

    @Test("Nothing at all is a Seed, and the stage table is ordered")
    func seed() {
        let growth = MiloGrowth.compute(events: [], unlocks: [])
        #expect(growth.points == 0 && growth.stage.number == 1 && growth.stage.name == "Seed")
        let thresholds = MiloGrowthStage.all.map(\.threshold)
        #expect(thresholds == thresholds.sorted() && Set(thresholds).count == thresholds.count)
        #expect(MiloGrowthStage.all.map(\.number) == Array(1 ... 6))
    }

    @Test("Replaying the same facts, or the same fact many times, adds nothing")
    func distinctOnly() {
        let one = Self.completion(1, period: "2026-12-10", dayOffset: 0)
        let once = MiloGrowth.compute(events: [one], unlocks: [])
        let many = MiloGrowth.compute(events: Array(repeating: one, count: 50), unlocks: [])
        #expect(once == many)
        #expect(once.points == MiloGrowth.pointsPerCompletedPeriod + MiloGrowth.pointsPerActiveDay)
    }

    @Test("A day's completions are capped, so splitting one day into many goals cannot farm growth")
    func perDayCap() {
        let events = (0 ..< 40).map { Self.completion(100 + $0, period: "2026-12-10", dayOffset: 0) }
        let growth = MiloGrowth.compute(events: events, unlocks: [])
        #expect(growth.points == MiloGrowth.completedPeriodsPerDay * MiloGrowth.pointsPerCompletedPeriod + MiloGrowth.pointsPerActiveDay)
    }

    @Test("Real days add up, in any order, to the same stage")
    func orderIndependent() throws {
        let events = (0 ..< 60).map { Self.completion(1, period: "p\($0)", dayOffset: $0) }
        let forward = MiloGrowth.compute(events: events, unlocks: [])
        let backward = MiloGrowth.compute(events: events.reversed(), unlocks: [])
        #expect(forward == backward)
        #expect(forward.points == 60 * (MiloGrowth.pointsPerCompletedPeriod + MiloGrowth.pointsPerActiveDay))
        #expect(forward.stage.name == "Seedling")
        #expect(forward.reachedAt[2] != nil && forward.reachedAt[3] != nil)
        #expect(try #require(forward.reachedAt[2]) < #require(forward.reachedAt[3]), "stages are dated by the event that crossed them")
    }

    @Test("Growth never goes down: more history can only raise it, and time is not an input")
    func noDecay() {
        var events: [AchievementEvent] = []
        var last = 0
        for day in 0 ..< 120 {
            events.append(Self.completion(1, period: "p\(day)", dayOffset: day))
            let growth = MiloGrowth.compute(events: events, unlocks: [])
            #expect(growth.points >= last)
            last = growth.points
        }
        // There is no `now` parameter at all; a long quiet gap is the same ledger and so the same Milo.
        #expect(MiloGrowth.compute(events: events, unlocks: []).points == last)
        #expect(MiloGrowth.compute(events: events, unlocks: []).fraction >= 0)
    }

    @Test("Screen time and bare taps are not sources: focus minutes, health totals and goals created add nothing")
    func notSources() {
        let date = Self.start
        let events: [AchievementEvent] = [
            .commitmentCreated(goalID: GoalID(), at: date),
            .focusSessionCompleted(sessionID: "a", minutes: 600, at: date, dayKey: DayKey(date, calendar: Self.utc)),
            .healthDayTotal(.steps, dayKey: DayKey(date, calendar: Self.utc), value: 99_999, at: date),
            .challengeJoined(challengeID: "c", at: date),
        ]
        #expect(MiloGrowth.compute(events: events, unlocks: []).points == 0)
    }

    @Test("Distinct social milestones count once and stop at their caps")
    func socialCaps() {
        let date = Self.start
        let circles = (0 ..< 12).map { AchievementEvent.circleJoined(
            circleID: CircleID(AchievementEngineTests.uuid(500 + $0)),
            at: date,
            atCreation: false
        ) }
        #expect(MiloGrowth.compute(events: circles + circles, unlocks: []).points == MiloGrowth.circleCap * MiloGrowth.pointsPerCircle)
        let cheers = (0 ..< 200).map { index in
            AchievementEvent.encouragementSent(
                to: "person\(index % 10)", tapID: "tap\(index)", at: date.addingTimeInterval(Double(index)),
                dayKey: DayKey(date, calendar: Self.utc)
            )
        }
        let cheered = MiloGrowth.compute(events: cheers, unlocks: [])
        #expect(cheered.points == MiloGrowth.encouragedPeoplePerDay, "three people in one day, once each, however many taps")
    }

    @Test("Milo's Best Friend waits for the Sapling stage and the old unlock stays valid")
    func bestFriend() throws {
        let definition = try #require(AchievementCatalog.definition(.milosBestFriend))
        #expect(definition.version == 2)
        #expect(definition.rule == .milo(.growthStage) && definition.target == MiloGrowthStage.bestFriend)
        #expect(MiloGrowthStage.stage(number: MiloGrowthStage.bestFriend)?.name == "Sapling")

        var ledger = AchievementLedger()
        let date = Self.start
        // Eight costumes would have unlocked version 1. That event no longer counts for anything...
        ledger.apply([.miloMilestone(.costumesOwned, value: 8, at: date)], definitions: AchievementCatalog.definitions, now: date)
        #expect(ledger.unlock(.milosBestFriend) == nil)
        // ...reaching the stage does.
        ledger.apply([.miloMilestone(.growthStage, value: 3, at: date)], definitions: AchievementCatalog.definitions, now: date)
        #expect(ledger.unlock(.milosBestFriend) == nil)
        ledger.apply([.miloMilestone(.growthStage, value: 4, at: date)], definitions: AchievementCatalog.definitions, now: date)
        #expect(ledger.unlock(.milosBestFriend)?.definitionVersion == 2)

        // Someone who had earned it under version 1 keeps it, at version 1.
        var earlier = AchievementLedger()
        let old = AchievementDefinition(
            id: .milosBestFriend, version: 1, title: "Milo's Best Friend", detail: "old", artworkID: "milo-badge",
            symbolName: "pawprint.fill", category: .personal, rarity: .rare, target: 8, rule: .milo(.costumesOwned)
        )
        earlier.apply([.miloMilestone(.costumesOwned, value: 8, at: date)], definitions: [old], now: date)
        #expect(earlier.unlock(.milosBestFriend)?.definitionVersion == 1)
        earlier.apply([], definitions: AchievementCatalog.definitions, now: date.addingTimeInterval(86_400))
        #expect(earlier.unlock(.milosBestFriend)?.definitionVersion == 1, "an unlock is kept at the version it was earned")
        #expect(earlier.unlock(.milosBestFriend) != nil)
    }
}

@Suite("Milo reactions")
struct MiloReactionCopyTests {
    static let moments: [MiloCelebrationMoment] = [
        .commitmentCompleted(title: "Morning run"), .commitmentCompleted(title: ""),
        .progressMilestone(percent: 25), .progressMilestone(percent: 50), .progressMilestone(percent: 75), .progressMilestone(percent: 100),
        .circleChallengeCompleted(circleName: "Mornings"), .circleChallengeCompleted(circleName: nil),
        .achievementEarned(title: "Locked In"), .achievementEarned(title: ""),
        .cosmeticUnlocked(name: "Laurel wreath"), .cosmeticUnlocked(name: ""),
        .growthStageReached(name: "Sapling"), .growthStageReached(name: ""),
        .welcomeBack, .upcomingCommitment(title: "Guitar", minutes: 20), .upcomingCommitment(title: "", minutes: 0),
    ]

    @Test("Every reaction line is encouraging: no guilt words in any of them")
    func noGuilt() {
        var lines: [String] = MiloCelebrationCopy.all
        for moment in Self.moments {
            for index in 0 ..< 4 {
                if let line = MiloMoments.celebrate(moment, index: index).line {
                    lines.append(line)
                }
            }
        }
        #expect(lines.count > 30)
        for line in lines {
            let lowered = line.lowercased()
            for word in MiloCelebrationCopy.bannedWords {
                #expect(!lowered.contains(word), "\"\(line)\" contains \"\(word)\"")
            }
            #expect(!lowered.isEmpty)
        }
    }

    @Test("Welcome back says nothing about the break")
    func welcomeBack() {
        for index in 0 ..< MiloCelebrationCopy.welcomeBack.count {
            let line = MiloMoments.celebrate(.welcomeBack, index: index).line ?? ""
            #expect(line.rangeOfCharacter(from: .decimalDigits) == nil, "no day counts")
            for word in ["day", "week", "month", "away", "while", "since", "long", "missed"] {
                #expect(!line.lowercased().contains(word), "\(line) mentions \(word)")
            }
            #expect(MiloMoments.celebrate(.welcomeBack, index: index).cue == .waving)
        }
    }

    @Test("Milestones fire once per step crossed: 25, 50, 75 and 100")
    func milestones() {
        #expect(MiloMoments.milestoneCrossed(from: 0, to: 0.2) == nil)
        #expect(MiloMoments.milestoneCrossed(from: 0, to: 0.25) == 25)
        #expect(MiloMoments.milestoneCrossed(from: 0.25, to: 0.49) == nil)
        #expect(MiloMoments.milestoneCrossed(from: 0.3, to: 0.5) == 50)
        #expect(MiloMoments.milestoneCrossed(from: 0.5, to: 0.8) == 75)
        #expect(MiloMoments.milestoneCrossed(from: 0.8, to: 1) == 100)
        #expect(MiloMoments.milestoneCrossed(from: 0, to: 1) == 100, "jumping straight to done is a finish, not four cheers")
        #expect(MiloMoments.milestoneCrossed(from: 0.6, to: 0.6) == nil)
        #expect(MiloMoments.milestoneCrossed(from: 0.9, to: 0.4) == nil, "going down is not a milestone")
    }

    @Test("The rule-based provider's reactions are advisory values only")
    func providerIsAdvisory() {
        let provider = RuleBasedMiloProvider()
        let reaction = provider.reaction(to: .achievementEarned(title: "Showed up"))
        #expect(reaction.line?.contains("Showed up") == true)
        #expect(provider.reaction(to: .upcomingCommitment(title: "Read", minutes: 30)).haptic == nil, "an upcoming commitment never buzzes")
    }
}
