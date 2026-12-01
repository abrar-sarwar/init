import Foundation
import InItCore
import Testing

@Suite("Collective progress")
struct CollectiveProgressTests {
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    let engine = CollectiveEngine(progression: ProgressionEngine(calendar: Self.utc))
    let circle = CircleID()
    let maya = UserID()
    let theo = UserID()
    let lin = UserID()

    /// Monday 30 November 2026, 00:00 UTC, plus `day` days and `hour` hours.
    private func at(_ day: Int, _ hour: Double = 12) -> Date {
        Date(timeIntervalSince1970: 1_795_996_800).addingTimeInterval(Double(day) * 86_400 + hour * 3600)
    }

    private func sharedGoal() -> CircleGoal {
        CircleGoal(circleID: circle, title: "Read more", category: .reading, createdBy: maya, createdAt: at(-30))
    }

    private func goal(_ owner: UserID, _ value: Double, _ cadence: GoalCadence = .daily, unit: String = "pages") -> Goal {
        Goal(
            ownerID: owner,
            title: "Read \(Int(value)) \(unit)",
            category: .reading,
            target: GoalTarget(metric: .count(unitLabel: unit), value: value, cadence: cadence),
            createdAt: at(-30)
        )
    }

    private func input(_ goal: Goal, to shared: CircleGoal, since: Date? = nil, _ entries: [ProgressEntry]) -> CollectiveEngine.Input {
        CollectiveEngine.Input(
            share: CommitmentShare(
                circleID: circle,
                circleGoalID: shared.id,
                goalID: goal.id,
                ownerID: goal.ownerID,
                sharedAt: since ?? at(-20)
            ),
            goal: goal,
            entries: entries
        )
    }

    private func entry(
        _ goal: Goal,
        _ value: Double,
        day: Int,
        source: ProgressSource = .manual,
        id: ProgressEntryID = ProgressEntryID()
    ) -> ProgressEntry {
        ProgressEntry(id: id, goalID: goal.id, value: value, recordedAt: at(day, 9), source: source)
    }

    @Test("Different personal targets count the same when each person keeps to their own")
    func normalized() {
        let shared = sharedGoal()
        let small = goal(maya, 5)
        let large = goal(theo, 50)
        // Wednesday: both have met their own target on each of the three days so far.
        let inputs = [
            input(small, to: shared, (0 ... 2).map { entry(small, 5, day: $0) }),
            input(large, to: shared, (0 ... 2).map { entry(large, 50, day: $0) }),
        ]
        let progress = engine.progress(for: shared, inputs: inputs, members: [maya, theo], asOf: at(2, 20))
        #expect(progress.participantCount == 2, "the denominator is the members taking part")
        #expect(abs(progress.total - 6.0 / 7.0) < 1e-9, "the numerator is the sum of each member's own completion")
        #expect(abs((progress.fraction ?? 0) - 3.0 / 7.0) < 1e-9)
        #expect(progress.contribution(of: maya)?.fraction == progress.contribution(of: theo)?.fraction)
        #expect(progress.week == DateInterval(start: at(0, 0), end: at(7, 0)))
    }

    @Test("Weekly commitments are a fraction of their own target, capped, and listed in an order unrelated to progress")
    func weekly() {
        let shared = sharedGoal()
        let half = goal(maya, 4, .weekly, unit: "runs")
        let over = goal(theo, 3, .weekly, unit: "runs")
        let inputs = [
            input(half, to: shared, [entry(half, 1, day: 0), entry(half, 1, day: 1)]),
            input(over, to: shared, [entry(over, 5, day: 1)]),
        ]
        let progress = engine.progress(for: shared, inputs: inputs, members: [maya, theo], asOf: at(3))
        #expect(progress.contribution(of: maya)?.fraction == 0.5)
        #expect(progress.contribution(of: theo)?.fraction == 1, "going over the target is still just done")
        #expect(progress.fraction == 0.75)
        #expect(progress.completedCount == 1)
        #expect(!progress.everyoneFinished)
        #expect(progress.contributions.map(\.ownerID.description) == [maya, theo].map(\.description).sorted())
    }

    @Test("Apple Health never reaches a shared total: not a Health-fed commitment, not a single Health entry")
    func healthStaysPrivate() {
        let shared = sharedGoal()
        var steps = Goal(
            ownerID: maya, title: "8,000 steps", category: .fitness,
            target: GoalTarget(metric: .count(unitLabel: "steps"), value: 8000, cadence: .daily), tracking: .automaticWhenAuthorized,
            trackingSource: .healthSteps, createdAt: at(-30)
        )
        #expect(CollectivePolicy.ineligibility(of: steps, for: maya) == .appleHealth)
        let manual = goal(theo, 1, .weekly, unit: "workouts")
        let inputs = [
            input(steps, to: shared, [entry(steps, 9000, day: 0, source: .healthKit)]),
            input(manual, to: shared, [entry(manual, 1, day: 0, source: .healthKit)]),
        ]
        let progress = engine.progress(for: shared, inputs: inputs, members: [maya, theo], asOf: at(1))
        #expect(progress.contribution(of: maya) == nil, "a Health-fed commitment is not counted at all")
        #expect(progress.participantCount == 1)
        #expect(progress.contribution(of: theo)?.fraction == 0, "an entry that came from Health adds nothing")
        #expect(progress.contribution(of: theo)?.hasData == false)

        // The same commitment checked in by hand is welcome.
        steps.tracking = .manual
        steps.trackingSource = nil
        #expect(CollectivePolicy.ineligibility(of: steps, for: maya) == nil)
        #expect(CollectivePolicy.ineligibility(of: steps, for: theo) == .notYours)
    }

    @Test("Leaving, unsharing and archiving remove a commitment from both sides of the fraction")
    func membershipAndChangedCommitments() {
        let shared = sharedGoal()
        let stays = goal(maya, 1, .weekly)
        let leaves = goal(theo, 1, .weekly)
        var unshared = input(goal(lin, 1, .weekly), to: shared, [])
        unshared = CollectiveEngine.Input(
            share: CommitmentShare(
                circleID: circle, circleGoalID: shared.id, goalID: unshared.goal.id, ownerID: lin, sharedAt: at(-20), endedAt: at(1)
            ),
            goal: unshared.goal,
            entries: [entry(unshared.goal, 1, day: 0)]
        )
        let inputs = [input(stays, to: shared, [entry(stays, 1, day: 0)]), input(leaves, to: shared, []), unshared]
        let everyone = engine.progress(for: shared, inputs: inputs, members: [maya, theo, lin], asOf: at(2))
        #expect(everyone.participantCount == 2, "an ended share no longer takes part")
        #expect(everyone.fraction == 0.5)
        let afterLeaving = engine.progress(for: shared, inputs: inputs, members: [maya, lin], asOf: at(2))
        #expect(afterLeaving.participantCount == 1)
        #expect(afterLeaving.fraction == 1, "someone leaving does not drag the circle down")

        var archived = stays
        archived.isArchived = true
        let gone = engine.progress(
            for: shared,
            inputs: [input(archived, to: shared, [entry(archived, 1, day: 0)])],
            members: [maya],
            asOf: at(2)
        )
        #expect(gone.fraction == nil)

        var retired = shared
        retired.archivedAt = at(1)
        #expect(engine.progress(for: retired, inputs: inputs, members: [maya, theo, lin], asOf: at(2)).contributions.isEmpty)
    }

    @Test("A duplicated entry counts once, and one person linking several commitments still counts as one person")
    func duplicatesAndAveraging() {
        let shared = sharedGoal()
        let weekly = goal(maya, 4, .weekly)
        let id = ProgressEntryID()
        let twice = [entry(weekly, 2, day: 0, id: id), entry(weekly, 2, day: 0, id: id)]
        let once = engine.progress(for: shared, inputs: [input(weekly, to: shared, twice)], members: [maya], asOf: at(1))
        #expect(once.fraction == 0.5)
        // The same share handed in twice is one share.
        let repeated = engine.progress(
            for: shared, inputs: [input(weekly, to: shared, twice), input(weekly, to: shared, twice)], members: [maya], asOf: at(1)
        )
        #expect(repeated.contribution(of: maya)?.commitmentCount == 1)

        let second = goal(maya, 2, .weekly, unit: "chapters")
        let other = goal(theo, 1, .weekly)
        let progress = engine.progress(
            for: shared,
            inputs: [input(weekly, to: shared, twice), input(second, to: shared, [entry(second, 2, day: 0)]), input(other, to: shared, [])],
            members: [maya, theo],
            asOf: at(1)
        )
        #expect(progress.contribution(of: maya)?.fraction == 0.75, "the average of 0.5 and 1")
        #expect(progress.contribution(of: maya)?.commitmentCount == 2)
        #expect(progress.participantCount == 2)
        #expect(progress.fraction == 0.375)
    }

    @Test("Nothing logged is 'no check-ins yet', an empty shared goal has no figure, and private goals keep their names")
    func missingDataEmptyAndPrivacy() {
        let shared = sharedGoal()
        let quiet = goal(maya, 3, .weekly)
        var shown = goal(theo, 3, .weekly)
        shown.visibility = .circles
        shown.sharedWith = [circle]
        let progress = engine.progress(
            for: shared, inputs: [input(quiet, to: shared, []), input(shown, to: shared, [entry(shown, 3, day: 0)])], members: [maya, theo],
            asOf: at(1)
        )
        let mine = progress.contribution(of: maya)
        #expect(mine?.fraction == 0)
        #expect(mine?.hasData == false)
        #expect(mine?.visibleTitles.isEmpty == true, "a private commitment's name is not shown to the circle")
        #expect(progress.contribution(of: theo)?.visibleTitles == [shown.title])
        #expect(progress.participantCount == 2, "someone who hasn't logged yet is still taking part")

        let empty = engine.progress(for: shared, inputs: [], members: [maya, theo], asOf: at(1))
        #expect(empty.fraction == nil)
        #expect(!empty.everyoneFinished)
        #expect(CollectiveEngine.combined([empty]).fraction == nil)
        #expect(CollectiveEngine.combined([empty, progress]).count == 2)
    }

    @Test("Linking midweek starts the week from that day; a share from next week is not counted yet")
    func midweek() {
        let shared = sharedGoal()
        let daily = goal(maya, 1)
        // Linked on Thursday: Thursday to Sunday is four days. Monday's check-in was before opting in.
        let joined = input(daily, to: shared, since: at(3, 15), [entry(daily, 1, day: 0), entry(daily, 1, day: 3)])
        let progress = engine.progress(for: shared, inputs: [joined], members: [maya], asOf: at(3, 20))
        #expect(progress.contribution(of: maya)?.fraction == 0.25)
        let future = input(daily, to: shared, since: at(8), [])
        #expect(engine.progress(for: shared, inputs: [future], members: [maya], asOf: at(3)).contributions.isEmpty)
    }

    @Test("Weeks follow the calendar in use, so a late Sunday check-in lands in the right week either side of a time zone")
    func weekBoundaries() throws {
        let shared = sharedGoal()
        let weekly = goal(maya, 1, .weekly)
        // Sunday 6 December, 23:30 UTC. In Auckland that is already Monday of the next week.
        let late = ProgressEntry(goalID: weekly.id, value: 1, recordedAt: at(6, 23.5))
        let utcWeek = engine.progress(for: shared, inputs: [input(weekly, to: shared, [late])], members: [maya], asOf: at(6, 23.75))
        #expect(utcWeek.fraction == 1)
        var auckland = Self.utc
        auckland.timeZone = try #require(TimeZone(identifier: "Pacific/Auckland"))
        let local = CollectiveEngine(progression: ProgressionEngine(calendar: auckland))
        let nextWeek = local.progress(for: shared, inputs: [input(weekly, to: shared, [late])], members: [maya], asOf: at(6, 23.75))
        #expect(nextWeek.week.start > utcWeek.week.start)
        #expect(nextWeek.fraction == 1, "it counts toward the week it happened in, locally")
        let earlier = local.progress(for: shared, inputs: [input(weekly, to: shared, [late])], members: [maya], asOf: at(5))
        #expect(earlier.fraction == 0, "and not toward the week before")
    }

    @Test("One big goal is how far along the whole of it is")
    func totals() {
        let shared = sharedGoal()
        let book = goal(maya, 300, .total(deadline: nil))
        let progress = engine.progress(
            for: shared, inputs: [input(book, to: shared, [entry(book, 100, day: -10), entry(book, 50, day: 1)])], members: [maya],
            asOf: at(2)
        )
        #expect(progress.contribution(of: maya)?.fraction == 0.5)
        #expect(progress.contribution(of: maya)?.hasData == true)
    }

    @Test("The garden only grows: finished weeks add up, removing progress later takes nothing away")
    func growth() {
        #expect(CircleGrowthStage.allCases.map(\.threshold) == [0, 1, 5, 15, 40])
        #expect(CircleGrowthStage.stage(forFinishedWeeks: 0) == .seed)
        #expect(CircleGrowthStage.stage(forFinishedWeeks: 4) == .sprout)
        #expect(CircleGrowthStage.stage(forFinishedWeeks: 15) == .pod)
        #expect(CircleGrowthStage.stage(forFinishedWeeks: 400) == .garden)

        let shared = sharedGoal()
        let a = goal(maya, 1, .weekly)
        let b = goal(theo, 1, .weekly)
        var garden = CircleGrowth()
        #expect(garden.stage == .seed)
        #expect(garden.unlockedDecorationIDs.isEmpty)
        let partial = engine.progress(
            for: shared, inputs: [input(a, to: shared, [entry(a, 1, day: 0)]), input(b, to: shared, [])], members: [maya, theo], asOf: at(1)
        )
        let first = garden.absorb(partial, at: at(1))
        #expect(garden.count == 1)
        #expect(garden.stage == .sprout)
        #expect(first.map(\.kind) == [.stage])
        #expect(garden.unlockedDecorationIDs == ["leaves"])
        #expect(garden.absorb(partial, at: at(2)).isEmpty, "the same week is not counted twice")
        #expect(garden.count == 1)

        let full = engine.progress(
            for: shared, inputs: [input(a, to: shared, [entry(a, 1, day: 0)]), input(b, to: shared, [entry(b, 1, day: 2)])],
            members: [maya, theo], asOf: at(3)
        )
        #expect(garden.absorb(full, at: at(3)).map(\.kind) == [.everyoneFinished])
        #expect(garden.count == 2)
        #expect(garden.finishedWeeksToNextStage == 3)
        #expect(abs(garden.progressToNextStage - 0.25) < 1e-9)

        // The check-ins are deleted afterwards, and a member leaves. This week's figure drops; the garden does not.
        let undone = engine.progress(for: shared, inputs: [input(a, to: shared, [])], members: [maya], asOf: at(4))
        #expect(undone.fraction == 0)
        #expect(garden.absorb(undone, at: at(4)).isEmpty)
        #expect(garden.count == 2)
        #expect(garden.stage == .sprout)
        #expect(garden.milestones.count == 2)

        // A week alone is not "everyone".
        var solo = CircleGrowth()
        let alone = engine.progress(for: shared, inputs: [input(a, to: shared, [entry(a, 1, day: 0)])], members: [maya], asOf: at(1))
        #expect(solo.absorb(alone, at: at(1)).map(\.kind) == [.stage])
    }

    @Test("The stored book links once, ends shares, and round-trips")
    func book() throws {
        let shared = sharedGoal()
        let mine = goal(maya, 1, .weekly)
        var book = CollectiveBook()
        book.save(shared)
        var renamed = shared
        renamed.title = "Read together"
        book.save(renamed)
        #expect(book.goals.map(\.title) == ["Read together"])
        let share = CommitmentShare(circleID: circle, circleGoalID: shared.id, goalID: mine.id, ownerID: maya, sharedAt: at(0))
        book.add(share)
        book.add(share)
        #expect(book.shares.count == 1)
        book.endShares(ownedBy: maya, in: circle, at: at(2))
        #expect(book.shares.first?.isActive == false)
        book.add(CommitmentShare(circleID: circle, circleGoalID: shared.id, goalID: mine.id, ownerID: maya, sharedAt: at(3)))
        #expect(book.shares.filter(\.isActive).count == 1, "sharing again after stopping starts a fresh link")
        book.endShare(goalID: mine.id, circleGoalID: shared.id, at: at(4))
        #expect(book.shares.allSatisfy { !$0.isActive })
        let restored = try JSONDecoder().decode(CollectiveBook.self, from: JSONEncoder().encode(book))
        #expect(restored == book)
    }
}
