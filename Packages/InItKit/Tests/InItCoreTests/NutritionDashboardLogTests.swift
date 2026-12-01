import Foundation
import InItCore
import Testing

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    return calendar
}

/// Monday 30 November 2026, 00:00 UTC, plus `day` days and `hour` hours.
private func at(_ day: Int, _ hour: Double = 12) -> Date {
    Date(timeIntervalSince1970: 1_795_996_800).addingTimeInterval(Double(day) * 86_400 + hour * 3600)
}

@Suite("Nutrition")
struct NutritionTests {
    let me = UserID()

    private func meal(
        _ name: String,
        kcal: Double? = nil,
        protein: Double? = nil,
        water: Double? = nil,
        at date: Date,
        id: UUID = UUID()
    ) -> NutritionEntry {
        NutritionEntry(
            id: id, ownerID: me, name: name, meal: .lunch, energyKilocalories: kcal, proteinGrams: protein, waterMilliliters: water,
            consumedAt: date, createdAt: date
        )
    }

    @Test("Remaining calories are the target minus what was logged, and an empty day is not zero")
    func remaining() {
        let target = NutritionTarget(energyKilocalories: 2000)
        let entries = [
            meal("Oats", kcal: 400, at: at(0, 8)),
            meal("Soup", kcal: 550, protein: 20, at: at(0, 13)),
            meal("Yesterday", kcal: 900, at: at(-1, 13))
        ]
        let day = NutritionLedger.day(containing: at(0, 15), entries: entries, target: target, calendar: utc)
        #expect(day.entries.map(\.name) == ["Oats", "Soup"])
        #expect(day.energyConsumed == 950)
        #expect(day.energyRemaining == 1050)
        #expect(day.protein == 20)
        #expect(day.water == nil, "nothing logged for water is unknown, not none")

        let empty = NutritionLedger.day(containing: at(2), entries: entries, target: target, calendar: utc)
        #expect(empty.energyConsumed == nil)
        #expect(empty.energyRemaining == nil, "no records never means nothing was eaten")
        #expect(NutritionLedger.day(containing: at(0), entries: entries, target: nil, calendar: utc).energyRemaining == nil)

        let over = NutritionLedger.day(
            containing: at(0),
            entries: entries + [meal("Feast", kcal: 1500, at: at(0, 19))],
            target: target,
            calendar: utc
        )
        #expect(over.energyRemaining == -450, "going over is shown as it is, not clamped")
    }

    @Test("A repeated tap is not logged twice; a second helping later is; edits and deletes work")
    func manualRecords() throws {
        var book = NutritionBook()
        let first = meal("Toast", kcal: 180, at: at(0, 8))
        try book.save(first)
        #expect(throws: NutritionError.duplicate) { try book.save(meal("toast ", kcal: 180, at: at(0, 8).addingTimeInterval(30))) }
        try book.save(meal("Toast", kcal: 180, at: at(0, 11)))
        #expect(book.entries.count == 2)

        var edited = first
        edited.energyKilocalories = 220
        edited.updatedAt = at(0, 9)
        try book.save(edited)
        #expect(book.entries.count == 2)
        #expect(book.entries(for: me, in: DateInterval(start: at(0, 0), end: at(1, 0))).compactMap(\.energyKilocalories).sorted() == [
            180,
            220
        ])

        #expect(throws: NutritionError.empty) { try book.save(meal("Nothing", at: at(0, 12))) }
        #expect(throws: NutritionError.invalidAmount) { try book.save(meal("Typo", kcal: -5, at: at(0, 12))) }
        #expect(throws: NutritionError.invalidAmount) { try book.save(meal("Typo", kcal: 250_000, at: at(0, 12))) }

        try book.delete(id: first.id, owner: me)
        #expect(book.entries.count == 1)
        #expect(throws: NutritionError.notFound) { try book.delete(id: first.id, owner: me) }
        #expect(throws: NutritionError.notFound) { try book.delete(id: book.entries[0].id, owner: UserID()) }
    }

    @Test("Apple Health records are imported once, kept separate per account, and not edited here")
    func healthImport() throws {
        var book = NutritionBook()
        func sample(_ id: String, kcal: Double, owner: UserID? = nil) -> NutritionEntry {
            NutritionEntry(
                ownerID: owner ?? me, name: "Dietary energy", meal: .snack, energyKilocalories: kcal, consumedAt: at(0, 10),
                provenance: .appleHealth(sampleID: id), createdAt: at(0, 10)
            )
        }
        #expect(book.importHealthRecords([sample("a", kcal: 300), sample("b", kcal: 120)], for: me) == 2)
        #expect(book.importHealthRecords([sample("a", kcal: 300), sample("c", kcal: 90)], for: me) == 1, "a sample already here is skipped")
        #expect(book.importHealthRecords([sample("z", kcal: 10, owner: UserID())], for: me) == 0)
        // A reader that hands the very same record over again (same id) adds nothing either.
        #expect(book.importHealthRecords(book.entries, for: me) == 0)
        #expect(book.entries.count == 3)
        var tampered = book.entries[0]
        tampered.energyKilocalories = 1
        #expect(throws: NutritionError.notEditable) { try book.save(tampered) }
        // A meal typed here is kept even when Health holds a similar record: they can't be told apart for sure.
        try book.save(NutritionEntry(
            ownerID: me,
            name: "Dietary energy",
            meal: .snack,
            energyKilocalories: 300,
            consumedAt: at(0, 10),
            createdAt: at(0, 10)
        ))
        #expect(book.entries.count == 4)
        #expect(book.isInUse(by: me))
        #expect(!book.isInUse(by: UserID()))
        book.targets[UserID().description] = NutritionTarget()
        #expect(MealKind.suggested(at: at(0, 7), calendar: utc) == .breakfast)
        #expect(MealKind.suggested(at: at(0, 19), calendar: utc) == .dinner)
    }
}

@Suite("Dashboard planning")
struct DashboardPlannerTests {
    let me = UserID()

    private func goal(
        _ title: String,
        _ category: GoalCategory,
        _ metric: GoalMetric,
        cadence: GoalCadence = .daily,
        source: TrackingSourceID? = nil
    ) -> Goal {
        Goal(
            ownerID: me, title: title, category: category, target: GoalTarget(metric: metric, value: 10, cadence: cadence),
            tracking: source == nil ? .manual : .automaticWhenAuthorized, trackingSource: source, createdAt: at(-5)
        )
    }

    @Test("The dashboard follows the person's goals: nobody is shown health or nutrition tiles they didn't ask for")
    func suggestions() {
        let reader = DashboardContext(goals: [goal("Read", .reading, .count(unitLabel: "pages"))], interests: [.reading, .fitness])
        #expect(DashboardPlanner.suggested(for: reader).map(\.kind) == [.reading])

        let runner = DashboardContext(goals: [
            goal("Steps", .fitness, .count(unitLabel: "steps"), source: .healthSteps),
            goal("Sleep", .sleep, .duration, source: .healthSleep),
            goal("Run", .fitness, .count(unitLabel: "runs"), cadence: .weekly, source: .healthWorkouts),
        ])
        #expect(DashboardPlanner.suggested(for: runner).map(\.kind) == [.steps, .workouts, .sleep])
        #expect(
            DashboardPlanner.suggested(for: DashboardContext(goals: runner.goals.reversed())) == DashboardPlanner.suggested(for: runner),
            "the order goals arrive in does not reorder the dashboard"
        )

        let student = DashboardContext(goals: [
            goal("Study", .education, .duration, source: .focusTimer),
            goal("Ship the app", .programming, .completion, cadence: .total(deadline: nil)),
        ])
        #expect(DashboardPlanner.suggested(for: student).map(\.kind) == [.focusTime, .studySessions, .projectMilestones])

        let saver = goal("Save", .finance, .quantity(unitLabel: "dollars"), cadence: .total(deadline: nil))
        #expect(DashboardPlanner.suggested(for: DashboardContext(goals: [saver])) == [DashboardModule(
            .customMeasurement,
            goalID: saver.id
        )])

        #expect(
            DashboardPlanner.suggested(for: DashboardContext(goals: [], interests: [.fitness, .wellness])).isEmpty,
            "interests alone add nothing"
        )
        let eating = DashboardContext(goals: [], usesNutrition: true)
        #expect(DashboardPlanner.suggested(for: eating).map(\.kind) == [.caloriesRemaining, .nutrition])
        var archived = goal("Old steps", .fitness, .count(unitLabel: "steps"), source: .healthSteps)
        archived.isArchived = true
        #expect(DashboardPlanner.suggested(for: DashboardContext(goals: [archived])).isEmpty)
    }

    @Test("Every module can be added by hand, the relevant ones first, and a custom layout is kept as arranged")
    func availableAndResolved() {
        let reading = goal("Read", .reading, .count(unitLabel: "pages"))
        let context = DashboardContext(goals: [reading], interests: [.reading])
        let available = DashboardPlanner.available(for: context)
        let kinds = Set(available.map(\.kind))
        #expect(kinds == Set(DashboardModuleKind.allCases), "nothing is withheld from Edit Dashboard")
        #expect(available.first?.kind == .reading)
        #expect(Set(available.map(\.id)).count == available.count, "no module is offered twice")
        #expect(available.contains(DashboardModule(.customMeasurement, goalID: reading.id)))

        #expect(DashboardPlanner.resolved(nil, context: context).map(\.kind) == [.reading])
        #expect(DashboardPlanner.resolved(DashboardConfiguration(modules: [DashboardModule(.water)]), context: context)
            .map(\.kind) == [.reading])
        let gone = GoalID()
        let custom = DashboardConfiguration(
            modules: [DashboardModule(.water), DashboardModule(.customMeasurement, goalID: gone), DashboardModule(.steps)],
            isCustomized: true
        )
        #expect(DashboardPlanner.resolved(custom, context: context).map(\.kind) == [.water, .steps], "a tile for a deleted goal drops out")
        #expect(
            DashboardPlanner.resolved(DashboardConfiguration(isCustomized: true), context: context).isEmpty,
            "an emptied dashboard stays empty"
        )
        #expect(DashboardModule(.steps, goalID: gone).goalID == nil)
        #expect(DashboardModuleKind.steps.healthSource == .healthSteps)
        #expect(DashboardModuleKind.water.isNutrition && !DashboardModuleKind.reading.isNutrition)
    }
}

@Suite("Activity log")
struct ActivityLogTests {
    let me = UserID()
    let engine = ProgressionEngine(calendar: utc)

    @Test("Every line comes from a record, a reading that updates in place stays one line, and completions appear once")
    func lines() {
        var steps = Goal(
            ownerID: me, title: "8,000 steps", category: .fitness, target: GoalTarget(
                metric: .count(unitLabel: "steps"),
                value: 8000,
                cadence: .daily
            ),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSteps, createdAt: at(-5)
        )
        steps.trackingSince = at(-5)
        let reading = Goal(
            ownerID: me, title: "Read", category: .reading, target: GoalTarget(
                metric: .count(unitLabel: "pages"),
                value: 20,
                cadence: .daily
            ),
            createdAt: at(-5)
        )
        let focus = Goal(
            ownerID: me,
            title: "Study",
            category: .education,
            target: GoalTarget(metric: .duration, value: 1800, cadence: .daily),
            createdAt: at(-5)
        )
        let savings = Goal(
            ownerID: me, title: "Save", category: .finance, target: GoalTarget(
                metric: .quantity(unitLabel: "dollars"),
                value: 500,
                cadence: .total(deadline: nil)
            ),
            createdAt: at(-5)
        )
        // Today's steps, synced three times: the same entry id each time, with a growing total.
        let today = StepGoal.entryID(goalID: steps.id, dayStart: at(0, 0))
        let syncs = [3000.0, 6500, 9100].enumerated().map { index, total in
            ProgressEntry(
                id: today,
                goalID: steps.id,
                value: total,
                recordedAt: at(0, 9 + Double(index) * 3),
                source: .healthKit,
                note: "From Apple Health"
            )
        }
        let input = ActivityLogBuilder.Input(
            goals: [steps, reading, focus, savings],
            entries: [
                steps.id: syncs,
                reading.id: [
                    ProgressEntry(goalID: reading.id, value: 12, recordedAt: at(0, 8)),
                    ProgressEntry(goalID: reading.id, value: 10, recordedAt: at(0, 21)),
                    ProgressEntry(goalID: reading.id, value: 30, recordedAt: at(0, 22)),
                    ProgressEntry(goalID: reading.id, value: 5, recordedAt: at(3, 8)), // in the future
                ],
                focus.id: [ProgressEntry(goalID: focus.id, value: 1500, recordedAt: at(-1, 10), source: .timer)],
                savings.id: [ProgressEntry(goalID: savings.id, value: 50, recordedAt: at(-2, 10))],
            ],
            meals: [NutritionEntry(
                ownerID: me,
                name: "Soup",
                meal: .lunch,
                energyKilocalories: 420,
                consumedAt: at(0, 13),
                createdAt: at(0, 13)
            )],
            achievements: [(AchievementCatalog.all[0], at(-3))]
        )
        let items = ActivityLogBuilder.items(from: input, engine: engine, now: at(0, 23))
        #expect(items.map(\.timestamp) == items.map(\.timestamp).sorted(by: >), "newest first")
        #expect(Set(items.map(\.id)).count == items.count)

        let health = items.filter { $0.kind == .healthSync }
        #expect(health.count == 1, "three syncs of one day are one line")
        #expect(health.first?.measure == .count(9100, unit: "steps"))
        #expect(health.first?.provenance == "Apple Health")
        #expect(health.first?.canCorrect == false)

        #expect(items.filter { $0.kind == .manualCheckIn }.count == 3, "the future entry is not shown")
        #expect(
            items.filter { $0.kind == .goalCompletion }.map(\.title).sorted() == ["8,000 steps", "Read"],
            "reaching a target is logged once per period"
        )
        #expect(items.first { $0.kind == .focusSession }?.measure == .seconds(1500))
        #expect(items.first { $0.kind == .customEntry }?.measure == .count(50, unit: "dollars"))
        #expect(items.first { $0.kind == .meal }?.measure == .kilocalories(420))
        #expect(items.first { $0.kind == .milestone }?.title == AchievementCatalog.all[0].title)
        let correctable = items.filter(\.canCorrect).map(\.kind)
        #expect(Set(correctable) == [.manualCheckIn, .customEntry, .meal], "only what the person entered can be changed here")

        #expect(ActivityLogBuilder.filtered(items, kinds: [.meal]).count == 1)
        #expect(ActivityLogBuilder.filtered(items, categories: [.reading]).allSatisfy { $0.category == .reading })
        #expect(ActivityLogBuilder.filtered(items, categories: [.reading]).count == 4)
        let yesterday = DateInterval(start: at(-1, 0), end: at(0, 0))
        #expect(ActivityLogBuilder.filtered(items, in: yesterday).map(\.kind) == [.focusSession])
        #expect(ActivityLogBuilder.filtered(items, kinds: [.meal], categories: [.reading]).isEmpty)
    }
}
