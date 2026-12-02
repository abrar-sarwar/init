import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

/// Scripted Apple Health nutrition for tests. Counts how often it is asked, so a test can show
/// that nothing is requested before the person taps.
private actor FakeNutritionHealth: NutritionHealthReading {
    /// One dietary sample as Health holds it: its own identifier, and what it says.
    struct Sample: Sendable {
        let id: String
        let name: String
        let energy: Double
        let date: Date
    }

    private var state: TrackingAuthorization
    private let samples: [Sample]
    private(set) var requests = 0
    private(set) var reads = 0

    init(samples: [Sample], state: TrackingAuthorization = .notDetermined) {
        self.samples = samples
        self.state = state
    }

    func authorization() async -> TrackingAuthorization {
        state
    }

    func requestAuthorization() async -> TrackingAuthorization {
        requests += 1
        state = .requested
        return state
    }

    func records(for user: UserID, in interval: DateInterval, now: Date) async throws -> [NutritionEntry] {
        reads += 1
        // As the HealthKit reader does: a new record value on every read, recognisable by its sample id alone.
        return samples.filter { $0.date >= interval.start && $0.date < interval.end && $0.date <= now }.map { sample in
            NutritionEntry(
                ownerID: user,
                name: sample.name,
                meal: .snack,
                energyKilocalories: sample.energy,
                consumedAt: sample.date,
                provenance: .appleHealth(sampleID: sample.id),
                createdAt: now
            )
        }
    }
}

/// Records which measures were asked for.
private actor MeasureSpy: NutritionHealthReading {
    private(set) var requested: [Set<NutritionMeasure>] = []
    func authorization() async -> TrackingAuthorization {
        .notDetermined
    }

    func authorization(for measures: Set<NutritionMeasure>) async -> TrackingAuthorization {
        .notDetermined
    }

    func requestAuthorization() async -> TrackingAuthorization {
        requested.append(Set(NutritionMeasure.allCases))
        return .requested
    }

    func requestAuthorization(for measures: Set<NutritionMeasure>) async -> TrackingAuthorization {
        requested.append(measures)
        return .requested
    }

    func records(for user: UserID, in interval: DateInterval, now: Date) async throws -> [NutritionEntry] {
        []
    }
}

/// `InMemoryGoalRepository` can't delete an entry, so this hides the ones deleted through it.
private actor DeletingGoalRepository: GoalRepository, EntryDeleting, ArchivedGoalsProviding {
    private let base: InMemoryGoalRepository
    private var deleted: Set<ProgressEntryID> = []

    init(base: InMemoryGoalRepository) {
        self.base = base
    }

    func goals(ownedBy userID: UserID) async throws -> [Goal] {
        try await base.goals(ownedBy: userID)
    }

    func goal(id: GoalID) async throws -> Goal {
        try await base.goal(id: id)
    }

    func save(_ goal: Goal) async throws {
        try await base.save(goal)
    }

    func entries(for goalID: GoalID) async throws -> [ProgressEntry] {
        try await base.entries(for: goalID).filter { !deleted.contains($0.id) }
    }

    func record(_ entry: ProgressEntry) async throws {
        deleted.remove(entry.id)
        try await base.record(entry)
    }

    func deleteEntry(id: ProgressEntryID) async {
        deleted.insert(id)
    }

    func archivedGoals(ownedBy _: UserID) async -> [Goal] {
        []
    }
}

/// The frozen clock every test here runs on.
private enum Clock {
    /// Thursday 17 December 2026, 09:00 UTC: mid-week and mid-month, so "this week" and "this month" differ.
    static let now = Date(timeIntervalSince1970: 1_797_498_000)
    static let hour: TimeInterval = 3600
    static let day: TimeInterval = 86_400
}

@Suite("Nutrition and the activity log")
@MainActor
struct NutritionActivityTests {
    private struct World {
        var dependencies: AppDependencies
        let goals: DeletingGoalRepository
        let nutrition: InMemoryNutritionRepository
        let me: UserID
        let calendar: Calendar
        var now: Date {
            Clock.now
        }
    }

    /// A fresh account with nothing in it, a UTC calendar with Monday weeks and a frozen clock.
    private func world(health: (any NutritionHealthReading)? = nil) -> World {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        calendar.firstWeekday = 2
        let me = UserID()
        let goals = DeletingGoalRepository(base: InMemoryGoalRepository())
        let nutrition = InMemoryNutritionRepository()
        var deps = AppDependencies.preview
        deps.currentUserID = me
        deps.goals = goals
        deps.goalMaintenance = goals
        deps.nutrition = nutrition
        deps.nutritionHealth = health
        deps.achievements = InMemoryAchievementRepository()
        deps.engine = ProgressionEngine(calendar: calendar)
        deps.dateProvider = FixedDateProvider(Clock.now)
        return World(dependencies: deps, goals: goals, nutrition: nutrition, me: me, calendar: calendar)
    }

    private func loaded(_ world: World) async -> NutritionViewModel {
        let viewModel = NutritionViewModel(dependencies: world.dependencies)
        await viewModel.load()
        return viewModel
    }

    /// Logs a meal through the form, the way the screen does.
    @discardableResult
    private func log(
        _ viewModel: NutritionViewModel,
        _ name: String,
        energy: String = "",
        protein: String = "",
        water: String = ""
    ) async -> NutritionEntry? {
        var draft = viewModel.newDraft()
        draft.name = name
        draft.energyText = energy
        draft.proteinText = protein
        draft.waterText = water
        return await viewModel.save(draft)
    }

    // MARK: Nutrition

    @Test("Remaining calories: no target, a target with nothing logged, a value, and over")
    func energyStates() async {
        let w = world()
        let viewModel = await loaded(w)
        #expect(viewModel.energyStatus == .noTarget(consumed: nil))
        #expect(viewModel.energyHeadline == "Nothing logged yet")
        #expect(viewModel.energyProgress == nil)
        #expect(!viewModel.hasEnergyTarget)

        // A target alone: the target is shown and nothing is reported as eaten or as left.
        var targets = viewModel.targetDraft()
        targets.energyText = "600"
        #expect(await viewModel.saveTarget(targets))
        #expect(viewModel.energyStatus == .nothingLogged(target: 600), "an empty day is not zero consumed")
        #expect(viewModel.energyHeadline == "Nothing logged yet")
        #expect(!viewModel.energyHeadline.contains("left"))
        #expect(viewModel.energyDetail.contains("Target 600 kcal"))
        #expect(viewModel.energyProgress == nil, "no bar is drawn for a day with no energy logged")
        #expect(viewModel.day?.energyRemaining == nil)

        // Water has no energy in it: the day still has nothing to subtract.
        #expect(await log(viewModel, "Water", water: "250") != nil)
        #expect(viewModel.energyStatus == .nothingLogged(target: 600))
        #expect(viewModel.energyHeadline == "No calories logged yet")

        #expect(await log(viewModel, "Lunch", energy: "450") != nil)
        #expect(viewModel.energyStatus == .remaining(150, consumed: 450, target: 600))
        #expect(viewModel.energyHeadline == "150 kcal left")
        #expect(viewModel.energyProgress == 0.75)

        #expect(await log(viewModel, "Dinner", energy: "200") != nil)
        #expect(viewModel.energyStatus == .over(by: 50, consumed: 650, target: 600), "over is reported, not clamped to zero")
        #expect(viewModel.energyHeadline == "Over by 50 kcal")
        #expect(viewModel.energyProgress == 1)
        #expect(await w.nutrition.target(for: w.me)?.energyKilocalories == 600, "logging never moves the target")

        // Without a target there is a total and nothing to count down from.
        let other = world()
        let untargeted = await loaded(other)
        #expect(await log(untargeted, "Toast", energy: "300") != nil)
        #expect(untargeted.energyStatus == .noTarget(consumed: 300))
        #expect(untargeted.energyHeadline == "300 kcal logged")
        #expect(untargeted.energyProgress == nil)
    }

    @Test("Protein and water targets are optional and clearing them works")
    func optionalTargets() async throws {
        let w = world()
        let viewModel = await loaded(w)
        #expect(Set(viewModel.stats.map(\.id)) == ["protein", "carbs", "fat", "water"])
        #expect(viewModel.stats.allSatisfy { $0.value == "Nothing logged" && $0.detail == nil })

        #expect(await viewModel.saveTarget(NutritionTargetDraft(proteinText: "100")))
        #expect(await w.nutrition.target(for: w.me) == NutritionTarget(proteinGrams: 100))
        var protein = try #require(viewModel.stats.first { $0.id == "protein" })
        #expect(protein.value == "Nothing logged")
        #expect(protein.detail == "Target 100 g")
        #expect(protein.progress == nil)

        #expect(await log(viewModel, "Eggs", protein: "40") != nil)
        protein = try #require(viewModel.stats.first { $0.id == "protein" })
        #expect(protein.value == "40 g")
        #expect(protein.detail == "of 100 g")
        #expect(protein.progress == 0.4)
        let water = try #require(viewModel.stats.first { $0.id == "water" })
        #expect(water.value == "Nothing logged")
        #expect(water.detail == nil)

        // Something that isn't a number, and an amount no day could hold, are refused with a reason.
        #expect(await !viewModel.saveTarget(NutritionTargetDraft(energyText: "lots")))
        #expect(viewModel.formError != nil)
        #expect(await !viewModel.saveTarget(NutritionTargetDraft(energyText: "900000")))
        #expect(viewModel.formError == NutritionError.invalidAmount.errorDescription)
        #expect(await w.nutrition.target(for: w.me) == NutritionTarget(proteinGrams: 100))

        #expect(await viewModel.saveTarget(NutritionTargetDraft()))
        #expect(await w.nutrition.target(for: w.me) == nil)
        #expect(viewModel.formError == nil)
    }

    @Test("A meal can be logged, edited and deleted")
    func addEditDelete() async throws {
        let w = world()
        let viewModel = await loaded(w)
        let blank = viewModel.newDraft()
        #expect(blank.isNew)
        #expect(blank.consumedAt == w.now)
        #expect(blank.meal == MealKind.suggested(at: w.now, calendar: w.calendar))

        let saved = try #require(await log(viewModel, "  Porridge  ", energy: "320", protein: "12"))
        #expect(saved.name == "Porridge")
        #expect(saved.provenance == .manual)
        #expect(viewModel.day?.entries.map(\.id) == [saved.id])
        #expect(viewModel.day?.energyConsumed == 320)

        var edit = try #require(viewModel.draft(for: saved))
        #expect(!edit.isNew)
        #expect(edit.energyText == "320")
        edit.energyText = "410"
        edit.meal = .snack
        let changed = try #require(await viewModel.save(edit))
        #expect(changed.id == saved.id)
        #expect(changed.createdAt == saved.createdAt)
        #expect(viewModel.day?.entries.count == 1, "editing keeps one record")
        #expect(viewModel.day?.energyConsumed == 410)
        #expect(viewModel.day?.entries.first?.meal == .snack)
        #expect(viewModel.day?.protein == 12)

        #expect(await viewModel.delete(changed))
        #expect(viewModel.day?.entries.isEmpty == true)
        #expect(viewModel.day?.energyConsumed == nil)
        // Deleting it again says it's gone rather than pretending.
        #expect(await !viewModel.delete(changed))
        #expect(viewModel.errorMessage == NutritionError.notFound.errorDescription)
    }

    @Test("A repeat of a meal just logged is refused with a message, and so are empty and unreadable forms")
    func refusals() async {
        let w = world()
        let viewModel = await loaded(w)
        #expect(await log(viewModel, "Banana", energy: "105") != nil)
        #expect(await log(viewModel, "banana ", energy: "105") == nil)
        #expect(viewModel.formError == NutritionError.duplicate.errorDescription)
        #expect(viewModel.day?.entries.count == 1)

        // Saving one form twice is one record, not a duplicate.
        var draft = viewModel.newDraft()
        draft.name = "Apple"
        draft.energyText = "95"
        #expect(await viewModel.save(draft) != nil)
        #expect(await viewModel.save(draft) != nil)
        #expect(viewModel.formError == nil)
        #expect(viewModel.day?.entries.count == 2)

        #expect(await log(viewModel, "   ") == nil)
        #expect(viewModel.formError == NutritionError.empty.errorDescription)
        #expect(await log(viewModel, "Typo", energy: "abc") == nil)
        #expect(viewModel.formError == "Use numbers only for calories, protein and water.")
        #expect(viewModel.day?.entries.count == 2)

        // Opening a new form starts clean.
        _ = viewModel.newDraft()
        #expect(viewModel.formError == nil)
    }

    @Test("A meal can't be logged ahead of time: a future time is brought back to now")
    func futureTimeClamped() async throws {
        let w = world()
        let viewModel = await loaded(w)
        var draft = viewModel.newDraft()
        draft.energyText = "500"
        draft.consumedAt = w.now.addingTimeInterval(2 * Clock.hour)
        let saved = try #require(await viewModel.save(draft))
        #expect(saved.consumedAt == w.now)
        #expect(viewModel.latestMealTime == w.now)
        #expect(viewModel.isShowingToday)
        #expect(viewModel.day?.entries.map(\.id) == [saved.id])
    }

    @Test("The day switcher reviews past days and never goes past today")
    func daySwitching() async throws {
        let w = world()
        let viewModel = await loaded(w)
        let today = w.calendar.startOfDay(for: w.now)
        #expect(viewModel.selectedDay == today)
        #expect(viewModel.dayTitle == "Today")
        #expect(!viewModel.canShowNextDay)
        await viewModel.showNextDay()
        #expect(viewModel.selectedDay == today, "there is no tomorrow to show")

        #expect(await log(viewModel, "Today's lunch", energy: "400") != nil)
        await viewModel.showPreviousDay()
        let yesterday = try #require(w.calendar.date(byAdding: .day, value: -1, to: today))
        #expect(viewModel.selectedDay == yesterday)
        #expect(viewModel.dayTitle == "Yesterday")
        #expect(viewModel.canShowNextDay)
        #expect(viewModel.day?.entries.isEmpty == true)
        #expect(viewModel.energyStatus == .noTarget(consumed: nil))
        #expect(viewModel.energyHeadline == "Nothing logged")

        // Correcting a past day: a new meal lands on the day being reviewed.
        let draft = viewModel.newDraft()
        #expect(w.calendar.startOfDay(for: draft.consumedAt) == yesterday)
        #expect(draft.consumedAt < w.now)
        #expect(await log(viewModel, "Forgotten dinner", energy: "700") != nil)
        #expect(viewModel.selectedDay == yesterday)
        #expect(viewModel.day?.entries.map(\.name) == ["Forgotten dinner"])

        await viewModel.showNextDay()
        #expect(viewModel.selectedDay == today)
        #expect(viewModel.day?.entries.map(\.name) == ["Today's lunch"])
        await viewModel.showNextDay()
        #expect(viewModel.selectedDay == today)

        // A record moved to another day is followed there, not lost from view.
        var moved = try #require(viewModel.day?.entries.first.flatMap { viewModel.draft(for: $0) })
        moved.consumedAt = w.now.addingTimeInterval(-2 * Clock.day)
        #expect(await viewModel.save(moved) != nil)
        #expect(viewModel.selectedDay == w.calendar.startOfDay(for: moved.consumedAt))
        #expect(viewModel.day?.entries.map(\.name) == ["Today's lunch"])
        await viewModel.showToday()
        #expect(viewModel.day?.entries.isEmpty == true)
    }

    @Test("Without Apple Health nutrition the screen says so and offers nothing to tap")
    func healthUnavailable() async {
        let w = world()
        let viewModel = await loaded(w)
        #expect(viewModel.healthAccess == .unavailable(reason: NutritionViewModel.healthUnavailableReason))
        await viewModel.connectHealth()
        await viewModel.importFromHealth()
        #expect(viewModel.healthAccess == .unavailable(reason: NutritionViewModel.healthUnavailableReason))
        #expect(viewModel.healthMessage == nil)
        #expect(viewModel.day?.entries.isEmpty == true)

        // Health present but unable to supply dietary data reports its own reason.
        let blocked = world(health: FakeNutritionHealth(samples: [], state: .unavailable(reason: "Health isn't available on this iPad.")))
        let other = await loaded(blocked)
        #expect(other.healthAccess == .unavailable(reason: "Health isn't available on this iPad."))
    }

    @Test("A water target asks Health for water only; all five are asked only from the explicit action")
    func perMeasureRequests() async {
        let spy = MeasureSpy()
        let w = world(health: spy)
        let viewModel = await loaded(w)
        #expect(await viewModel.saveTarget(NutritionTargetDraft(waterText: "2000")))
        #expect(viewModel.targetMeasures == [.water])
        await viewModel.connectHealth()
        #expect(await spy.requested == [[.water]], "a water target requests dietaryWater and nothing else")
        #expect(viewModel.connectedMeasures == [.water])
        #expect(viewModel.canConnectEverything)
        await viewModel.connectHealthEverything()
        #expect(await spy.requested == [[.water], Set(NutritionMeasure.allCases)])
        #expect(!viewModel.canConnectEverything)
    }

    @Test("Apple Health is explained, asked only on a tap, and imports each record once")
    func healthExplainedRequestedImportedOnce() async throws {
        let health = FakeNutritionHealth(samples: [
            .init(id: "hk-1", name: "Yoghurt", energy: 150, date: Clock.now.addingTimeInterval(-2 * Clock.hour)),
            .init(id: "hk-2", name: "Flat white", energy: 120, date: Clock.now.addingTimeInterval(-Clock.hour)),
            .init(id: "hk-3", name: "Yesterday's pasta", energy: 640, date: Clock.now.addingTimeInterval(-Clock.day)),
        ])
        let w = world(health: health)
        let viewModel = await loaded(w)

        // Loading the screen reads the status and asks for nothing.
        #expect(viewModel.healthAccess == .notConnected)
        #expect(await health.requests == 0)
        for promise in ["read-only", "only what your targets use", "separate from activity", "never writes"] {
            #expect(NutritionViewModel.healthExplanation.contains(promise))
        }
        await viewModel.importFromHealth()
        #expect(await health.reads == 0, "nothing is read before the person connects")

        await viewModel.connectHealth()
        #expect(await health.requests == 1)
        #expect(viewModel.healthAccess == .connected)
        #expect(viewModel.day?.entries.isEmpty == true, "connecting alone imports nothing")

        await viewModel.importFromHealth()
        #expect(viewModel.healthMessage == "2 new records imported from Apple Health")
        #expect(viewModel.day?.entries.map(\.name) == ["Yoghurt", "Flat white"], "only the shown day is imported")
        #expect(viewModel.day?.energyConsumed == 270)

        await viewModel.importFromHealth()
        #expect(viewModel.healthMessage == "Nothing new to import")
        #expect(viewModel.day?.entries.count == 2)
        #expect(await health.requests == 1)

        // Health records keep their provenance and can't be changed here.
        let record = try #require(viewModel.day?.entries.first)
        #expect(record.provenance.label == "From Apple Health")
        #expect(viewModel.draft(for: record) == nil)
        #expect(await !viewModel.delete(record))
        #expect(viewModel.errorMessage == NutritionError.notEditable.errorDescription)
        #expect(viewModel.day?.entries.count == 2)

        // A later load keeps the connection without asking again.
        await viewModel.showPreviousDay()
        #expect(viewModel.healthAccess == .connected)
        #expect(viewModel.healthMessage == nil)
        await viewModel.importFromHealth()
        #expect(viewModel.healthMessage == "1 new record imported from Apple Health")
        #expect(await health.requests == 1)
    }

    // MARK: Activity log

    private struct Log {
        let world: World
        let reading: Goal
        let focus: Goal
        let steps: Goal
        let pagesToday: ProgressEntry
        let manualFocus: ProgressEntry
        let timerFocus: ProgressEntry
        let stepsToday: ProgressEntry
        let meal: NutritionEntry
        let healthMeal: NutritionEntry
    }

    /// Nine records over four days: manual check-ins, a timer session, a Health reading and two meals.
    private func seededLog() async throws -> Log {
        let w = world()
        let now = w.now
        func makeGoal(_ title: String, _ category: GoalCategory, _ metric: GoalMetric, _ value: Double, _ cadence: GoalCadence) -> Goal {
            Goal(
                ownerID: w.me, title: title, category: category, target: GoalTarget(metric: metric, value: value, cadence: cadence),
                createdAt: now.addingTimeInterval(-60 * Clock.day)
            )
        }
        let reading = makeGoal("Read", .reading, .count(unitLabel: "pages"), 500, .weekly)
        let focus = makeGoal("Deep work", .education, .duration, 7200, .daily)
        var steps = makeGoal("Walk", .fitness, .count(unitLabel: "steps"), 8000, .daily)
        steps.tracking = .automaticWhenAuthorized
        steps.trackingSource = .healthSteps
        for goal in [reading, focus, steps] {
            try await w.goals.save(goal)
        }
        let pagesToday = ProgressEntry(goalID: reading.id, value: 12, recordedAt: now.addingTimeInterval(-Clock.hour))
        let manualFocus = ProgressEntry(goalID: focus.id, value: 1500, recordedAt: now.addingTimeInterval(-3 * Clock.hour))
        let timerFocus = ProgressEntry(goalID: focus.id, value: 1500, recordedAt: now.addingTimeInterval(-2 * Clock.hour), source: .timer)
        let stepsToday = ProgressEntry(
            goalID: steps.id,
            value: 4200,
            recordedAt: now.addingTimeInterval(-Clock.hour / 2),
            source: .healthKit
        )
        let earlier = [
            ProgressEntry(goalID: reading.id, value: 8, recordedAt: now.addingTimeInterval(-Clock.day)),
            ProgressEntry(goalID: reading.id, value: 5, recordedAt: now.addingTimeInterval(-10 * Clock.day)),
            ProgressEntry(goalID: reading.id, value: 3, recordedAt: now.addingTimeInterval(-40 * Clock.day)),
        ]
        for entry in [pagesToday, manualFocus, timerFocus, stepsToday] + earlier {
            try await w.goals.record(entry)
        }
        let mealTime = now.addingTimeInterval(-4 * Clock.hour)
        let meal = NutritionEntry(
            ownerID: w.me,
            name: "Oats",
            meal: .breakfast,
            energyKilocalories: 320,
            consumedAt: mealTime,
            createdAt: mealTime
        )
        let healthMeal = NutritionEntry(
            ownerID: w.me,
            name: "Protein shake",
            meal: .snack,
            energyKilocalories: 180,
            consumedAt: now.addingTimeInterval(-5 * Clock.hour),
            provenance: .appleHealth(sampleID: "hk-shake"),
            createdAt: now
        )
        try await w.nutrition.save(meal)
        #expect(await w.nutrition.importHealthRecords([healthMeal], for: w.me) == 1)
        return Log(
            world: w,
            reading: reading,
            focus: focus,
            steps: steps,
            pagesToday: pagesToday,
            manualFocus: manualFocus,
            timerFocus: timerFocus,
            stepsToday: stepsToday,
            meal: meal,
            healthMeal: healthMeal
        )
    }

    private func loaded(_ log: Log) async -> ActivityLogViewModel {
        let viewModel = ActivityLogViewModel(dependencies: log.world.dependencies)
        await viewModel.load()
        return viewModel
    }

    private func line(_ entry: ProgressEntry, in viewModel: ActivityLogViewModel) -> ActivityLogItem? {
        viewModel.items.first { $0.id == "entry|\(entry.id)" }
    }

    private func line(_ meal: NutritionEntry, in viewModel: ActivityLogViewModel) -> ActivityLogItem? {
        viewModel.items.first { $0.reference == .meal(meal.id) }
    }

    @Test("The log is newest first and grouped by calendar day; an empty log has no lines")
    func groupedByDay() async throws {
        let empty = ActivityLogViewModel(dependencies: world().dependencies)
        await empty.load()
        #expect(empty.items.isEmpty)
        #expect(empty.sections.isEmpty, "nothing is invented for an empty log")
        #expect(empty.availableKinds.isEmpty)
        #expect(!empty.hasActiveFilters)

        let l = try await seededLog()
        let viewModel = await loaded(l)
        let calendar = l.world.calendar
        #expect(viewModel.items.count == 9)
        #expect(viewModel.items.map(\.timestamp) == viewModel.items.map(\.timestamp).sorted(by: >))

        let sections = viewModel.sections
        #expect(sections.map(\.items.count) == [6, 1, 1, 1])
        #expect(sections.map(\.day) == sections.map(\.day).sorted(by: >))
        #expect(sections.prefix(2).map(\.title) == ["Today", "Yesterday"])
        #expect(sections.first?.day == calendar.startOfDay(for: l.world.now))
        for section in sections {
            #expect(section.items.allSatisfy { calendar.startOfDay(for: $0.timestamp) == section.day })
            #expect(section.items.map(\.timestamp) == section.items.map(\.timestamp).sorted(by: >))
        }
        #expect(sections.flatMap(\.items) == viewModel.items, "every record appears exactly once")
    }

    @Test("Filters by kind, by goal category and by date range, alone and together")
    func filters() async throws {
        let l = try await seededLog()
        let viewModel = await loaded(l)
        // Only what occurs is offered, in the standard order.
        #expect(viewModel.availableKinds == [.manualCheckIn, .healthSync, .focusSession, .meal])
        #expect(viewModel.availableCategories == [.fitness, .education, .reading])

        viewModel.toggle(.manualCheckIn)
        #expect(viewModel.hasActiveFilters)
        #expect(viewModel.filteredItems.count == 5)
        #expect(viewModel.filteredItems.allSatisfy { $0.kind == .manualCheckIn })
        viewModel.toggle(.meal)
        #expect(viewModel.filteredItems.count == 7, "kinds add up")
        viewModel.toggle(.manualCheckIn)
        #expect(viewModel.filteredItems.map(\.kind) == [.meal, .meal])
        viewModel.toggle(.meal)
        #expect(!viewModel.hasActiveFilters)

        viewModel.toggle(.reading)
        #expect(viewModel.filteredItems.count == 4)
        #expect(viewModel.filteredItems.allSatisfy { $0.category == .reading })
        viewModel.toggle(.education)
        #expect(viewModel.filteredItems.count == 6)
        viewModel.clearFilters()

        var counts: [ActivityLogViewModel.DateRange: Int] = [:]
        for range in ActivityLogViewModel.DateRange.allCases {
            viewModel.range = range
            counts[range] = viewModel.filteredItems.count
        }
        #expect(counts == [.all: 9, .today: 6, .week: 7, .month: 8])
        #expect(ActivityLogViewModel.DateRange.allCases.map(\.rawValue) == ["all", "today", "week", "month"])

        // Together: this week's reading is two check-ins.
        viewModel.range = .week
        viewModel.toggle(.reading)
        #expect(viewModel.filteredItems.map(\.measure) == [.count(12, unit: "pages"), .count(8, unit: "pages")])
        #expect(viewModel.sections.count == 2)

        // A combination nothing matches is an empty result over a log that still has records.
        viewModel.toggle(.meal)
        #expect(viewModel.sections.isEmpty)
        #expect(!viewModel.items.isEmpty)
        viewModel.clearFilters()
        #expect(!viewModel.hasActiveFilters)
        #expect(viewModel.sections.flatMap(\.items).count == 9)
    }

    @Test("Editing a manual check-in keeps one line and changes its value")
    func editingKeepsOneLine() async throws {
        let l = try await seededLog()
        let viewModel = await loaded(l)
        let pages = try #require(line(l.pagesToday, in: viewModel))
        #expect(pages.canCorrect)
        var draft = try #require(await viewModel.entryDraft(for: pages))
        #expect(draft.unitLabel == "pages")
        #expect(draft.valueText == "12")

        draft.valueText = "0"
        #expect(await !viewModel.save(draft))
        #expect(viewModel.formError == "Enter an amount greater than zero.")
        draft.valueText = "twenty"
        #expect(await !viewModel.save(draft))
        #expect(line(l.pagesToday, in: viewModel)?.measure == .count(12, unit: "pages"), "a refused edit changes nothing")

        draft.valueText = "20"
        draft.recordedAt = l.world.now.addingTimeInterval(Clock.day)
        #expect(await viewModel.save(draft))
        #expect(viewModel.formError == nil)
        #expect(viewModel.items.count == 9, "the same record, not a second one")
        let edited = try #require(line(l.pagesToday, in: viewModel))
        #expect(edited.measure == .count(20, unit: "pages"))
        #expect(edited.timestamp == l.world.now, "a time ahead of now is brought back to now")
        let stored = try await l.world.goals.entries(for: l.reading.id)
        #expect(stored.count == 4)
        #expect(stored.first { $0.id == l.pagesToday.id }?.value == 20)

        // Durations are stored in seconds and corrected in minutes.
        let session = try #require(line(l.manualFocus, in: viewModel))
        var minutes = try #require(await viewModel.entryDraft(for: session))
        #expect(minutes.unitLabel == "minutes")
        #expect(minutes.valueText == "25")
        minutes.valueText = "40"
        #expect(await viewModel.save(minutes))
        #expect(line(l.manualFocus, in: viewModel)?.measure == .seconds(2400))
        #expect(viewModel.items.count == 9)

        // A meal typed here is corrected in the meal form, and stays one line too.
        let meal = try #require(line(l.meal, in: viewModel))
        var mealDraft = try #require(await viewModel.mealDraft(for: meal))
        #expect(mealDraft.original?.id == l.meal.id)
        mealDraft.energyText = "400"
        #expect(await NutritionViewModel(dependencies: l.world.dependencies).save(mealDraft) != nil)
        await viewModel.load()
        #expect(line(l.meal, in: viewModel)?.measure == .kilocalories(400))
        #expect(viewModel.items.count == 9)
    }

    @Test("Deleting a manual record removes its line; without a store that can delete, check-ins offer no delete")
    func deleting() async throws {
        let l = try await seededLog()
        let viewModel = await loaded(l)
        let pages = try #require(line(l.pagesToday, in: viewModel))
        #expect(viewModel.canDelete(pages))
        #expect(await viewModel.delete(pages))
        #expect(line(l.pagesToday, in: viewModel) == nil)
        #expect(viewModel.items.count == 8)
        #expect(try await l.world.goals.entries(for: l.reading.id).count == 3)
        // Its form can no longer be opened.
        #expect(await viewModel.entryDraft(for: pages) == nil)

        let meal = try #require(line(l.meal, in: viewModel))
        #expect(viewModel.canDelete(meal))
        #expect(await viewModel.delete(meal))
        #expect(line(l.meal, in: viewModel) == nil)
        #expect(viewModel.items.count == 7)
        #expect(await viewModel.mealDraft(for: meal) == nil)

        // No delete without a store that supports it: the check-in can still be edited, and stays.
        var limited = l.world.dependencies
        limited.goalMaintenance = nil
        let other = ActivityLogViewModel(dependencies: limited)
        await other.load()
        let session = try #require(line(l.manualFocus, in: other))
        #expect(session.canCorrect)
        #expect(!other.canDelete(session))
        #expect(await !other.delete(session))
        #expect(line(l.manualFocus, in: other) != nil)
        #expect(await other.entryDraft(for: session) != nil)
    }

    @Test("Records from Apple Health and the focus timer are read-only and say why")
    func healthRowsAreReadOnly() async throws {
        let l = try await seededLog()
        let viewModel = await loaded(l)
        let steps = try #require(line(l.stepsToday, in: viewModel))
        #expect(steps.kind == .healthSync)
        #expect(!steps.canCorrect)
        #expect(!viewModel.canDelete(steps))
        #expect(await viewModel.entryDraft(for: steps) == nil)
        #expect(await !viewModel.delete(steps))
        #expect(ActivityLogViewModel.readOnlyReason(for: steps) == "From Apple Health: change it in the Health app.")
        #expect(line(l.stepsToday, in: viewModel)?.measure == .count(4200, unit: "steps"))

        let shake = try #require(line(l.healthMeal, in: viewModel))
        #expect(!shake.canCorrect)
        #expect(await viewModel.mealDraft(for: shake) == nil)
        #expect(await !viewModel.delete(shake))
        #expect(ActivityLogViewModel.readOnlyReason(for: shake) == "From Apple Health: change it in the Health app.")

        let timer = try #require(line(l.timerFocus, in: viewModel))
        #expect(!timer.canCorrect)
        #expect(await viewModel.entryDraft(for: timer) == nil)
        #expect(ActivityLogViewModel.readOnlyReason(for: timer) != nil)
        let pages = try #require(line(l.pagesToday, in: viewModel))
        #expect(ActivityLogViewModel.readOnlyReason(for: pages) == nil, "a record the person made has no such reason")
        #expect(viewModel.items.count == 9)

        // Today's step count updating in place is still one line, not one per sync.
        var synced = l.stepsToday
        synced.value = 5100
        synced.recordedAt = l.world.now
        try await l.world.goals.record(synced)
        await viewModel.load()
        #expect(viewModel.items.filter { $0.kind == .healthSync }.map(\.measure) == [.count(5100, unit: "steps")])
        #expect(viewModel.items.count == 9)
    }
}
