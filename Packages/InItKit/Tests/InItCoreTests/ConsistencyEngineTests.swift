import Foundation
import InItCore
import InItFixtures
import Testing

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    return calendar
}

/// Monday 5 October 2026, 00:00 UTC, plus `day` days and `hour` hours.
private func at(_ day: Int, _ hour: Double = 12) -> Date {
    Date(timeIntervalSince1970: 1_791_158_400).addingTimeInterval(Double(day) * 86_400 + hour * 3600)
}

private func key(_ day: Int) -> DayKey {
    DayKey(at(day), calendar: utc)
}

private let me = UserID()

private func goal(
    _ title: String,
    _ category: GoalCategory = .fitness,
    _ target: GoalTarget,
    kind: HealthGoalKind? = nil,
    startDay: Int = 0
) -> Goal {
    Goal(ownerID: me, title: title, category: category, target: target, healthKind: kind, createdAt: at(startDay, 0))
}

private func entry(_ goal: Goal, day: Int, hour: Double = 12, value: Double = 1, id: ProgressEntryID = ProgressEntryID()) -> ProgressEntry {
    ProgressEntry(id: id, goalID: goal.id, value: value, recordedAt: at(day, hour))
}

private let sessions3 = GoalTarget(metric: .count(unitLabel: "sessions"), value: 3, cadence: .weekly)
private let practice20 = GoalTarget(metric: .duration, value: 20 * 60, cadence: .daily)

@Suite("Thirty days of consistency")
struct ConsistencyEngineTests {
    private func days(_ goal: Goal, _ entries: [ProgressEntry], now day: Int, hour: Double = 23) -> Set<DayKey> {
        ConsistencyEngine.qualifyingDays(for: goal, entries: entries, calendar: utc, now: at(day, hour))
    }

    @Test("A daily goal counts the days its target was met, once each, however it was logged")
    func dailyGoal() {
        let practice = goal("Practice guitar", .music, practice20)
        let entries = [
            entry(practice, day: 0, value: 1200),
            entry(practice, day: 1, value: 600),
            entry(practice, day: 2, hour: 9, value: 600),
            entry(practice, day: 2, hour: 18, value: 600),
            entry(practice, day: 3, hour: 9, value: 1200),
            entry(practice, day: 3, hour: 18, value: 1200),
        ]
        #expect(days(practice, entries, now: 3) == [key(0), key(2), key(3)], "half a session is not a kept day; two sessions are one day")
    }

    @Test("Several workouts in one day are one consistency day")
    func manyEventsOneDay() {
        let gym = goal("Go to the gym", .fitness, sessions3)
        let entries = (0 ..< 3).map { entry(gym, day: 0, hour: 8 + Double($0) * 3) }
        #expect(days(gym, entries, now: 0) == [key(0)])
    }

    @Test("The same imported activity delivered twice earns nothing extra")
    func duplicateImports() {
        let gym = goal("Go to the gym", .fitness, sessions3)
        let workout = entry(gym, day: 1, id: ProgressEntryID(StableID.uuid("workout-1")))
        let again = entry(gym, day: 1, hour: 13, id: ProgressEntryID(StableID.uuid("workout-1")))
        #expect(days(gym, [workout, again, workout], now: 1) == [key(1)])
        // Had it counted twice, two sessions on Monday and one on Tuesday would have met a 3-a-week plan.
        let tuesday = entry(gym, day: 2)
        #expect(days(gym, [workout, again, tuesday], now: 6) == [key(1), key(2)])
    }

    @Test("A three-day-a-week plan that is kept counts the whole week: rest days are part of the plan")
    func plannedRestDays() {
        let gym = goal("Go to the gym", .fitness, sessions3)
        let kept = [0, 2, 4].map { entry(gym, day: $0) }
        #expect(days(gym, kept, now: 6) == Set((0 ... 6).map(key)))
        // Midweek, with the plan already complete, only the days that have arrived count.
        let early = [0, 1, 2].map { entry(gym, day: $0) }
        #expect(days(gym, early, now: 3) == Set((0 ... 3).map(key)))
        // Two of three sessions: the days trained count, the rest of the week doesn't yet.
        let partial = [0, 2].map { entry(gym, day: $0) }
        #expect(days(gym, partial, now: 6) == [key(0), key(2)])
    }

    @Test("Training more than the plan asks for earns nothing extra")
    func noRewardForExcess() {
        let gym = goal("Go to the gym", .fitness, sessions3)
        let planned = [0, 2, 4].map { entry(gym, day: $0) }
        let everyDay = (0 ... 6).map { entry(gym, day: $0) } + (0 ... 6).map { entry(gym, day: $0, hour: 18) }
        #expect(days(gym, planned, now: 6) == days(gym, everyDay, now: 6))
        #expect(days(gym, everyDay, now: 6).count == 7)
    }

    @Test("Rest days are not counted from before the goal existed")
    func restDaysStartWithTheGoal() {
        let gym = goal("Go to the gym", .fitness, sessions3, startDay: 3)
        let entries = [3, 4, 5].map { entry(gym, day: $0) }
        #expect(days(gym, entries, now: 6) == Set((3 ... 6).map(key)))
    }

    @Test("Missing days costs nothing already earned, and days don't need to be in a row")
    func missedDays() {
        let practice = goal("Practice guitar", .music, practice20)
        let first = (0 ..< 10).map { entry(practice, day: $0, value: 1200) }
        let later = (20 ..< 30).map { entry(practice, day: $0, value: 1200) }
        #expect(days(practice, first, now: 19).count == 10, "ten quiet days later the first ten still stand")
        #expect(days(practice, first + later, now: 29).count == 20)
    }

    @Test("Entries dated in the future or before the goal began are ignored")
    func outOfRangeEntries() {
        let practice = goal("Practice guitar", .music, practice20, startDay: 5)
        let entries = [entry(practice, day: 2, value: 1200), entry(practice, day: 6, value: 1200), entry(practice, day: 9, value: 1200)]
        #expect(days(practice, entries, now: 7) == [key(6)])
    }

    @Test("A one-off target counts the days progress was made on it")
    func totalGoal() {
        let book = goal(
            "Finish the novel",
            .reading,
            GoalTarget(metric: .quantity(unitLabel: "pages"), value: 300, cadence: .total(deadline: nil))
        )
        let entries = [entry(book, day: 0, value: 20), entry(book, day: 0, hour: 20, value: 10), entry(book, day: 4, value: 5)]
        #expect(days(book, entries, now: 10) == [key(0), key(4)])
    }

    @Test("A weekly check-in is one commitment: weighing in every day earns no more than weighing in once")
    func repeatedWeighing() {
        let plan = goal("Lose weight", .wellness, .completion(cadence: .weekly), kind: .loseWeight)
        let once = [entry(plan, day: 1)]
        let daily = (0 ... 6).flatMap { day in [entry(plan, day: day, hour: 7), entry(plan, day: day, hour: 21)] }
        #expect(days(plan, once, now: 6) == days(plan, daily, now: 6))
    }

    @Test("Goals that share a costume earn it together: a day counts once however many of them were kept")
    func sharedTrack() {
        let gym = goal("Go to the gym", .fitness, sessions3)
        let muscle = goal("Strength training", .fitness, sessions3, kind: .buildMuscle)
        let weight = goal("Lose weight", .wellness, .completion(cadence: .weekly), kind: .loseWeight)
        let guitar = goal("Practice guitar", .music, practice20)
        let entries: [GoalID: [ProgressEntry]] = [
            gym.id: [entry(gym, day: 0), entry(gym, day: 1)],
            muscle.id: [entry(muscle, day: 0), entry(muscle, day: 2)],
            weight.id: [],
            guitar.id: [entry(guitar, day: 0, value: 1200)],
        ]
        let result = ConsistencyEngine.qualifyingDays(goals: [gym, muscle, weight, guitar], entries: entries, calendar: utc, now: at(6))
        #expect(result[.gym] == [key(0), key(1), key(2)], "three goals, one outfit, three distinct days")
        #expect(result[.musician] == [key(0)])
        #expect(result.count == 2)
        // A fourth fitness goal with nothing logged changes nothing.
        let another = goal("Move every day", .fitness, practice20)
        let more = ConsistencyEngine.qualifyingDays(
            goals: [gym, muscle, weight, guitar, another],
            entries: entries,
            calendar: utc,
            now: at(6)
        )
        #expect(more == result, "creating another goal grants no credit")
    }

    @Test("Thirty kept days on a three-a-week plan arrive in about a month, the same as a daily plan")
    func thirtyDays() {
        let gym = goal("Go to the gym", .fitness, sessions3)
        var entries: [ProgressEntry] = []
        for week in 0 ..< 5 {
            entries += [0, 2, 4].map { entry(gym, day: week * 7 + $0) }
        }
        // Four kept weeks are 28 days; the fifth week's first two sessions make it 30.
        #expect(days(gym, entries, now: 27).count == 28)
        #expect(days(gym, entries, now: 28).count == 29)
        #expect(days(gym, entries, now: 30).count == ConsistencyEngine.requiredDays)
        // Someone who met a daily target every one of those days is at 31 by then: the same month.
        let daily = goal("Move every day", .fitness, practice20)
        let everyDay = (0 ... 30).map { entry(daily, day: $0, value: 1200) }
        #expect(days(daily, everyDay, now: 30).count == 31)
    }
}

@Suite("Reward ledger")
struct RewardLedgerTests {
    private func credited(_ range: ClosedRange<Int>) -> [CostumeTrackID: Set<DayKey>] {
        [.gym: Set(range.map(key))]
    }

    @Test("Crediting is idempotent and never accepts a day that hasn't happened or isn't a day")
    func credit() {
        var account = RewardAccount()
        let first = account.credit(credited(0 ... 4), today: key(4), now: at(4))
        #expect(first.added[.gym]?.count == 5)
        #expect(account.credit(credited(0 ... 4), today: key(4), now: at(4)).isEmpty)
        #expect(account.dayCount(for: .gym) == 5)
        let future = account.credit(credited(5 ... 9), today: key(6), now: at(6))
        #expect(future.added[.gym] == [key(5), key(6)])
        let junk = account.credit(
            [.gym: [DayKey(rawValue: "soon"), DayKey(rawValue: "2026-13-40"), DayKey(rawValue: "")]],
            today: key(40),
            now: at(40)
        )
        #expect(junk.isEmpty)
        #expect(account.dayCount(for: .gym) == 7)
    }

    @Test("A day stays credited when the goal behind it is changed, finished or deleted")
    func earnedDaysAreKept() {
        var goal = goal("Practice guitar", .music, practice20)
        let entries = (0 ..< 12).map { entry(goal, day: $0, value: 1200) }
        var account = RewardAccount()
        let before = ConsistencyEngine.qualifyingDays(goals: [goal], entries: [goal.id: entries], calendar: utc, now: at(12))
        account.credit(before, today: key(12), now: at(12))
        #expect(account.dayCount(for: .musician) == 12)

        // The target is raised to an hour a day. None of the old sessions meet it, and none are taken back.
        goal.target = GoalTarget(metric: .duration, value: 3600, cadence: .daily)
        let after = ConsistencyEngine.qualifyingDays(goals: [goal], entries: [goal.id: entries], calendar: utc, now: at(13))
        #expect(after.isEmpty)
        account.credit(after, today: key(13), now: at(13))
        #expect(account.dayCount(for: .musician) == 12)

        // The goal is deleted outright: nothing to compute from, and the ledger is unchanged.
        account.credit(ConsistencyEngine.qualifyingDays(goals: [], entries: [:], calendar: utc, now: at(14)), today: key(14), now: at(14))
        #expect(account.dayCount(for: .musician) == 12)
    }

    @Test("Milestones are reported once each, at 1, 10, 20, 25 and 30 days")
    func milestones() {
        var account = RewardAccount()
        var seen: [Int] = []
        for day in 0 ..< 35 {
            seen += account.credit(credited(day ... day), today: key(day), now: at(day)).milestones.map(\.days)
        }
        #expect(seen == [1, 10, 20, 25, 30])
        #expect(account.milestones.map(\.days) == [1, 10, 20, 25, 30])
        // A jump straight past several thresholds reports each of them, still once.
        var jumper = RewardAccount()
        #expect(jumper.credit(credited(0 ... 21), today: key(21), now: at(21)).milestones.map(\.days) == [1, 10, 20])
        #expect(jumper.credit(credited(0 ... 21), today: key(21), now: at(21)).milestones.isEmpty)
    }

    @Test("An outfit is issued at thirty credited days, exactly once, and never from a number handed in")
    func issueOnce() {
        var account = RewardAccount()
        account.credit(credited(0 ... 28), today: key(28), now: at(28))
        #expect(account.issue(track: .gym, outfitID: "gym", now: at(28)) == nil, "29 days is not 30")
        account.credit(credited(29 ... 29), today: key(29), now: at(29))
        let issued = account.issue(track: .gym, outfitID: "gym", now: at(29))
        #expect(issued?.outfitID == "gym")
        #expect(account.issue(track: .gym, outfitID: "gym", now: at(30)) == nil, "a second claim returns nothing")
        #expect(account.entitlements.count == 1)
        #expect(account.issue(track: .musician, outfitID: "musician", now: at(30)) == nil, "another outfit has its own days")
        #expect(account.uncelebrated.map(\.track) == [.gym])
        account.markCelebrated(track: .gym, at: at(30))
        #expect(account.uncelebrated.isEmpty)
        #expect(account.entitlement(for: .gym)?.celebratedAt == at(30))
    }

    @Test("One account's days and outfits never appear on another")
    func accountIsolation() {
        var book = RewardBook()
        let other = UserID()
        book.update(me) { _ = $0.credit(credited(0 ... 29), today: key(29), now: at(29)) }
        #expect(book.update(me) { $0.issue(track: .gym, outfitID: "gym", now: at(29)) } != nil)
        #expect(book.account(for: other).dayCount(for: .gym) == 0)
        #expect(book.account(for: other).entitlements.isEmpty)
        #expect(book.update(other) { $0.issue(track: .gym, outfitID: "gym", now: at(29)) } == nil)
        #expect(book.account(for: me).dayCount(for: .gym) == 30)
    }

    @Test("The ledger survives being written and read back, including files from before a field existed")
    func persistence() throws {
        var book = RewardBook()
        book.update(me) { account in
            _ = account.credit(credited(0 ... 29), today: key(29), now: at(29))
            _ = account.issue(track: .gym, outfitID: "gym", now: at(29))
            _ = account.markCelebrated(goal: GoalID())
        }
        let data = try JSONEncoder().encode(book)
        let restored = try JSONDecoder().decode(RewardBook.self, from: data)
        #expect(restored == book)
        #expect(restored.account(for: me).entitlement(for: .gym) != nil)
        let old = try JSONDecoder().decode(RewardBook.self, from: Data(#"{"accounts":{"someone":{"days":{"gym":["2026-10-05"]}}}}"#.utf8))
        #expect(old.accounts["someone"]?.dayCount(for: .gym) == 1)
        #expect(old.accounts["someone"]?.entitlements.isEmpty == true)
    }

    @Test("A goal's creation is celebrated once, not again when it is loaded or restored")
    func goalCelebratedOnce() async {
        let repository = InMemoryRewardRepository()
        let goal = GoalID()
        #expect(await repository.markCelebrated(goal: goal, for: me))
        #expect(await repository.markCelebrated(goal: goal, for: me) == false)
        #expect(await repository.account(for: me).hasCelebrated(goal: goal))
        #expect(await repository.markCelebrated(goal: goal, for: UserID()), "another account has its own record")
    }

    @Test("The in-memory repository issues an outfit once however often it is asked")
    func repositoryIssuesOnce() async {
        let repository = InMemoryRewardRepository()
        await repository.credit(credited(0 ... 29), to: me, today: key(29), now: at(29))
        async let first = repository.issueEntitlement(track: .gym, outfitID: "gym", to: me, now: at(29))
        async let second = repository.issueEntitlement(track: .gym, outfitID: "gym", to: me, now: at(29))
        let results = await [first, second].compactMap { $0 }
        #expect(results.count == 1)
        #expect(await repository.account(for: me).entitlements.count == 1)
    }

    @Test("Progress reads off the ledger: equipped, in progress and locked are told apart by real state")
    func summary() {
        var account = RewardAccount()
        account.credit([.gym: Set((0 ... 17).map(key)), .musician: Set((0 ... 29).map(key))], today: key(29), now: at(29))
        _ = account.issue(track: .musician, outfitID: "musician", now: at(29))
        let gym = goal("Go to the gym", .fitness, sessions3)
        let study = goal("Study every day", .education, practice20)
        let progress = RewardSummary.progress(account: account, activeGoals: [gym, study], owned: [CosmeticRef(.outfit, "chef")])
        func item(_ id: CostumeTrackID) -> CostumeProgress? {
            progress.first { $0.track.id == id }
        }
        #expect(item(.gym)?.days == 18 && item(.gym)?.remaining == 12 && item(.gym)?.status == .inProgress)
        #expect(item(.gym)?.countLine == "18 / 30 consistency days")
        #expect(item(.gym)?.remainingLine == "12 more qualifying days to unlock.")
        #expect(item(.musician)?.status == .unlocked)
        #expect(item(.scholar)?.status == .inProgress, "a live goal with no days yet is in progress, at zero")
        #expect(item(.scholar)?.days == 0)
        #expect(item(.chef)?.status == .unlocked, "an outfit owned from before stays owned")
        #expect(item(.runner)?.status == .locked)
        #expect(RewardSummary.next(progress)?.track.id == .gym)
        #expect(RewardSummary.next(RewardSummary.progress(account: account, activeGoals: [], owned: [])) == nil)
    }
}

@Suite("Goals and the outfits they count toward")
struct CostumeTrackTests {
    private let catalog = CostumeTrackCatalog.standard

    private func track(_ title: String, _ category: GoalCategory, kind: HealthGoalKind? = nil) -> CostumeTrackID? {
        catalog.track(for: goal(title, category, .completion(cadence: .daily), kind: kind))?.id
    }

    @Test("Every health goal kind counts toward an outfit, and the fitness ones share Gym Milo")
    func healthKinds() {
        let gymKinds: [HealthGoalKind] = [
            .loseWeight, .gainWeight, .maintainWeight, .buildMuscle, .improveStrength, .exerciseConsistently, .increaseSteps,
            .improveNutrition, .stayHydrated,
        ]
        for kind in gymKinds {
            #expect(track(kind.title, kind.category, kind: kind) == .gym, "\(kind)")
        }
        #expect(track("Cardio", .fitness, kind: .improveEndurance) == .runner)
        #expect(track("Sleep well", .sleep, kind: .improveSleep) == .rested)
    }

    @Test("Goals are matched by what they are about, most specific first")
    func titlesAndCategories() {
        #expect(track("Go to the gym consistently", .fitness) == .gym)
        #expect(track("Run 3 times a week", .fitness) == .runner)
        #expect(track("Practise my sport", .sports) == .gym)
        #expect(track("Study every day", .education) == .scholar)
        #expect(track("Learn a language", .education) == .linguist)
        #expect(track("Practice Spanish", .other) == .linguist)
        #expect(track("Build an app", .programming) == .developer)
        #expect(track("Learn a new tool", .technology) == .developer)
        #expect(track("Learn guitar", .music) == .musician)
        #expect(track("Read more", .reading) == .bookworm)
        #expect(track("Cook something new", .hobby) == .chef)
        #expect(track("Take photos every day", .creative) == .photographer)
        #expect(track("Sketch every day", .creative) == .artist)
        #expect(track("Make something every day", .creative) == .artist)
        #expect(track("Hike every weekend", .hobby) == .explorer)
        #expect(track("Launch my startup", .career) == .founder)
        #expect(track("Run my business better", .career) == .founder, "a business is not a run")
    }

    @Test("Private and unrelated goals are not sorted into an outfit by a word they happen to contain")
    func noFalseMatches() {
        #expect(track("Save for a camera", .finance) == nil)
        #expect(track("Call family every Sunday", .relationships) == nil)
        #expect(track("Start meditating", .other) == nil, "\"start\" contains \"art\" but is not about art")
        #expect(track("Apply to opportunities", .career) == nil, "\"apply\" is not \"app\"")
        #expect(track("Take a quiet moment", .wellness) == nil)
        #expect(track("Spend less time on my phone", .habitReduction) == nil)
    }

    @Test("Every track earns a real outfit, and every earned outfit belongs to a track")
    func catalogAgreement() {
        let cosmetics = CosmeticCatalog.standard
        #expect(Set(catalog.tracks.map(\.id)).count == catalog.tracks.count)
        #expect(Set(catalog.tracks.map(\.outfitID)).count == catalog.tracks.count)
        for track in catalog.tracks {
            let item = cosmetics.item(.outfit, track.outfitID)
            #expect(item?.unlock == .consistency(track.id), "\(track.name)")
            #expect(item?.name == track.name)
            #expect(cosmetics.item(for: track.id)?.id == track.outfitID)
            #expect(track.requirement.contains("30 days"))
        }
        #expect(cosmetics.earnedOutfits.count == catalog.tracks.count)
        let named = [
            "gym",
            "scholar",
            "developer",
            "musician",
            "chef",
            "bookworm",
            "photographer",
            "artist",
            "runner",
            "explorer",
            "linguist",
            "founder"
        ]
        #expect(Set(catalog.tracks.map(\.id.rawValue)).isSuperset(of: named), "the twelve areas in the product brief")
    }

    @Test("A day key is the person's calendar day, and sorts like one")
    func dayKeys() throws {
        #expect(key(0).rawValue == "2026-10-05")
        #expect(key(0) < key(1) && key(26) < key(27))
        #expect(key(0).isValid)
        #expect(DayKey(rawValue: "2026-1-5").isValid == false)
        #expect(key(3).date(in: utc) == at(3, 0))
        var tokyo = utc
        tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        #expect(DayKey(at(0, 20), calendar: tokyo).rawValue == "2026-10-06", "8pm UTC is already tomorrow in Tokyo")
    }
}
