import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("Milo cosmetics and achievements")
struct CosmeticsTests {
    /// Making a goal is not an achievement worth a costume: nothing unlocks from creating one.
    @Test func creatingAGoalUnlocksNoCostume() {
        let fromCreation = CosmeticCatalog.standard.items.filter { $0.unlock == .achievement(.firstGoal) }
        #expect(fromCreation.isEmpty, "unlocked by creating a goal: \(fromCreation.map(\.name))")
    }

    private let catalog = CosmeticCatalog.standard
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test("The catalog has the twelve named outfits, unique ids, and a default per slot")
    func catalogShape() {
        let outfits = Set(catalog.items(in: .outfit).map(\.id))
        #expect(CosmeticCatalog.namedOutfitIDs.count == 12)
        #expect(outfits.isSuperset(of: CosmeticCatalog.namedOutfitIDs))
        #expect(Set(catalog.items.map(\.ref)).count == catalog.items.count)
        for slot in CosmeticSlot.allCases {
            let item = catalog.item(slot, slot.defaultID)
            #expect(item != nil, "\(slot) has a default item")
            #expect(item?.unlock == .free)
        }
        #expect(catalog.item(.outfit, "classic")?.regions.isEmpty == true, "Default Milo wears nothing")
    }

    @Test("Nothing is for sale and basic customisation is never locked")
    func freeBasics() {
        let now = date(2026, 7, 1)
        // The leaf is a reward slot: Milo starts without it and earns it, so it is the one slot that
        // offers no choice on day one.
        for slot in CosmeticSlot.allCases where slot != .headLeaf {
            let free = catalog.items(in: slot)
                .filter { catalog.state(of: $0, owned: [], earned: [], now: now, calendar: calendar) == .owned }
            #expect(free.count >= 3, "\(slot) offers real choice from day one")
        }
        // Outfits tied to an area of life are earned; the rest of the wardrobe stays free from day one.
        #expect(catalog.items(in: .outfit).filter { $0.unlock == .free }.count >= 3)
    }

    @Test("Outfits tied to a goal are earned by consistency: locked until issued, never unlocked by an achievement")
    func earnedOutfits() throws {
        let now = date(2026, 7, 1)
        let everyAchievement = Set(AchievementCatalog.all.map(\.id))
        for id in ["gym", "scholar", "programmer", "musician", "chef", "explorer", "runner", "bookworm", "founder"] {
            let item = try #require(catalog.item(.outfit, id))
            guard case let .locked(requirement) = catalog
                .state(of: item, owned: [], earned: everyAchievement, now: now, calendar: calendar) else {
                Issue.record("\(item.name) should start locked, whatever achievements are held")
                continue
            }
            #expect(requirement.contains("30 days of consistency"), "\(item.name): \(requirement)")
            #expect(catalog.state(of: item, owned: [item.ref], earned: [], now: now, calendar: calendar) == .owned)
        }
        #expect(catalog.item(.outfit, "programmer")?.name == "Developer Milo")
        for achievement in AchievementCatalog.all {
            #expect(catalog.rewards(for: achievement.id).isDisjoint(with: Set(catalog.earnedOutfits.map(\.ref))))
        }
        // A look that wears an outfit not yet earned is put back to the default; an earned one is kept.
        let worn = MiloAppearance(colorID: "sky", outfitID: "gym")
        #expect(catalog.sanitized(worn, owned: [], earned: [], now: now, calendar: calendar).outfitID == "classic")
        #expect(catalog.sanitized(worn, owned: [CosmeticRef(.outfit, "gym")], earned: [], now: now, calendar: calendar).outfitID == "gym")
    }

    @Test("Achievements unlock their cosmetics; locked pieces explain how")
    func achievementUnlocks() throws {
        let cowboy = try #require(catalog.item(.outfit, "cowboy"))
        let now = date(2026, 7, 1)
        guard case let .locked(requirement) = catalog.state(of: cowboy, owned: [], earned: [], now: now, calendar: calendar) else {
            Issue.record("Cowboy Milo should start locked")
            return
        }
        #expect(requirement.contains("Game on"))
        #expect(catalog.state(of: cowboy, owned: [], earned: [.firstChallenge], now: now, calendar: calendar) == .owned)
        #expect(catalog.rewards(for: .firstChallenge) == [CosmeticRef(.outfit, "cowboy")])
        for item in catalog.items {
            if case let .achievement(id) = item.unlock {
                #expect(AchievementCatalog.achievement(id) != nil, "\(item.name) points at a real achievement")
            }
        }
    }

    @Test("Seasonal pieces can be picked up in season and are kept afterwards")
    func seasonal() throws {
        let winter = try #require(catalog.item(.outfit, "winter"))
        guard case .locked = catalog.state(of: winter, owned: [], earned: [], now: date(2026, 7, 1), calendar: calendar) else {
            Issue.record("Winter Milo is out of season in July")
            return
        }
        guard case .available = catalog.state(of: winter, owned: [], earned: [], now: date(2026, 12, 20), calendar: calendar) else {
            Issue.record("Winter Milo is available in December")
            return
        }
        #expect(catalog.state(of: winter, owned: [winter.ref], earned: [], now: date(2026, 7, 1), calendar: calendar) == .owned)
    }

    @Test("Putting something on takes off whatever shares its spot, and outfits come off again")
    func fit() throws {
        var look = MiloAppearance()
        try catalog.equip(#require(catalog.item(.hat, "beanie")), on: &look)
        try catalog.equip(#require(catalog.item(.accessory, "glasses")), on: &look)
        let removed = try catalog.equip(#require(catalog.item(.outfit, "scholar")), on: &look)
        #expect(Set(removed.map(\.id)) == ["beanie", "glasses"])
        #expect(look.hatID == "none" && look.accessoryID == "none" && look.outfitID == "scholar")
        // A piece that doesn't overlap mixes freely.
        #expect(try catalog.equip(#require(catalog.item(.accessory, "star")), on: &look).isEmpty)
        #expect(try catalog.equip(#require(catalog.item(.shoes, "sneakers")), on: &look).isEmpty)
        try catalog.equip(#require(catalog.item(.outfit, "classic")), on: &look)
        #expect(look.outfitID == "classic" && look.accessoryID == "star" && look.shoesID == "sneakers")
    }

    @Test("A stale or tampered look is cleaned up instead of trusted")
    func sanitize() {
        let look = MiloAppearance(colorID: "peach", outfitID: "astronaut", accessoryID: "glasses", hatID: "crown", shoesID: "made-up")
        let now = date(2026, 7, 1)
        let clean = catalog.sanitized(look, owned: [], earned: [], now: now, calendar: calendar)
        #expect(clean == MiloAppearance(colorID: "peach", accessoryID: "glasses"))
        let earned = catalog.sanitized(look, owned: [], earned: [.sevenDays, .firstCommitment], now: now, calendar: calendar)
        #expect(earned.outfitID == "astronaut")
        #expect(earned.hatID == "none", "the crown doesn't fit under the helmet")
    }

    @Test("Appearances saved before the wardrobe still decode")
    func legacyDecoding() throws {
        let legacy = Data(#"{"colorID":"peach","outfitID":"explorer","accessoryID":"star"}"#.utf8)
        let look = try JSONDecoder().decode(MiloAppearance.self, from: legacy)
        #expect(look.colorID == "peach" && look.outfitID == "explorer" && look.accessoryID == "star")
        #expect(look.version == 1, "it is still the version it was saved as")
        #expect(look.headLeafID == "firstLeaf", "and it keeps the leaf Milo always had")
        let roundTrip = try JSONDecoder().decode(
            MiloAppearance.self,
            from: JSONEncoder().encode(MiloAppearance(hatID: "cap", shoesID: "boots"))
        )
        #expect(roundTrip.hatID == "cap" && roundTrip.shoesID == "boots")
    }

    @Test("Achievement stats count met commitments and distinct active days, never streaks")
    func stats() {
        let owner = UserID()
        let start = date(2026, 6, 1)
        let daily = Goal(
            ownerID: owner, title: "Practice", category: .music,
            target: GoalTarget(metric: .duration, value: 600, cadence: .daily), createdAt: start
        )
        let total = Goal(
            ownerID: owner, title: "Save", category: .finance,
            target: GoalTarget(metric: .quantity(unitLabel: "dollars"), value: 100, cadence: .total(deadline: nil)), createdAt: start
        )
        let entries = [
            ProgressEntry(goalID: daily.id, value: 600, recordedAt: date(2026, 6, 2), source: .timer),
            ProgressEntry(goalID: daily.id, value: 300, recordedAt: date(2026, 6, 4)),
            ProgressEntry(goalID: daily.id, value: 300, recordedAt: date(2026, 6, 4).addingTimeInterval(3600)),
            ProgressEntry(goalID: daily.id, value: 100, recordedAt: date(2026, 6, 9)),
            ProgressEntry(goalID: total.id, value: 60, recordedAt: date(2026, 6, 9)),
            ProgressEntry(goalID: daily.id, value: 600, recordedAt: date(2026, 8, 1)), // in the future: ignored
        ]
        let stats = AchievementStats.progressStats(goals: [daily, total], entries: entries, calendar: calendar, now: date(2026, 6, 10))
        #expect(stats.goalsCreated == 2)
        #expect(stats.commitmentsCompleted == 2, "June 2 and June 4 met the daily target; the savings goal is not there yet")
        #expect(stats.activeDays == 3)
        #expect(stats.focusSessions == 1)
        let earned = AchievementEngine.newlyEarned(stats: stats, alreadyEarned: [.firstGoal], now: date(2026, 6, 10)).map(\.achievementID)
        #expect(earned == [.firstCommitment, .firstFocusSession])
        #expect(AchievementCatalog.achievement(.sevenDays)?.progress(stats) == 3)
    }

    @Test("Recording and granting are idempotent")
    func repository() async {
        let repository = InMemoryAchievementRepository()
        let user = UserID()
        let first = EarnedAchievement(achievementID: .firstGoal, earnedAt: date(2026, 6, 1))
        await repository.record([first], for: user)
        await repository.record([EarnedAchievement(achievementID: .firstGoal, earnedAt: date(2026, 7, 1))], for: user)
        #expect(await repository.earned(for: user) == [first])
        await repository.grant([CosmeticRef(.hat, "party")], to: user)
        await repository.grant([CosmeticRef(.hat, "party")], to: user)
        #expect(await repository.ownedCosmetics(for: user) == [CosmeticRef(.hat, "party")])
        #expect(await repository.ownedCosmetics(for: UserID()).isEmpty)
    }
}
