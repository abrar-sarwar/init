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

/// Monday 30 November 2026, 00:00 UTC, plus `day` days and `hour` hours.
private func at(_ day: Int, _ hour: Double = 12) -> Date {
    Date(timeIntervalSince1970: 1_795_996_800).addingTimeInterval(Double(day) * 86_400 + hour * 3600)
}

private let me = UserID()

private func meal(
    _ name: String,
    _ kind: MealKind = .lunch,
    kcal: Double? = nil,
    protein: Double? = nil,
    carbs: Double? = nil,
    fat: Double? = nil,
    water: Double? = nil,
    hour: Double = 12,
    from provenance: NutritionProvenance = .manual
) -> NutritionEntry {
    NutritionEntry(
        ownerID: me, name: name, meal: kind, energyKilocalories: kcal, proteinGrams: protein, carbohydrateGrams: carbs, fatGrams: fat,
        waterMilliliters: water, consumedAt: at(0, hour), provenance: provenance, createdAt: at(0, hour)
    )
}

@Suite("Meals, macros and saved meals")
struct NutritionExtrasTests {
    @Test("No field is required: a name alone is a meal, and so is a single amount")
    func optionalFields() throws {
        var book = NutritionBook()
        try book.save(meal("Lunch with friends"))
        try book.save(meal("", fat: 12))
        try book.save(meal("", carbs: 40, hour: 13))
        #expect(throws: NutritionError.empty) { try book.save(meal("   ")) }
        #expect(throws: NutritionError.invalidAmount) { try book.save(meal("Typo", carbs: -1)) }
        #expect(throws: NutritionError.invalidAmount) { try book.save(meal("Typo", fat: 90_000)) }
        let day = NutritionLedger.day(
            containing: at(0),
            entries: book.entries,
            target: NutritionTarget(energyKilocalories: 2000),
            calendar: utc
        )
        #expect(day.entries.count == 3)
        #expect(day.energyConsumed == nil, "nothing logged carried calories, so none are claimed")
        #expect(day.energyRemaining == nil)
        #expect(day.protein == nil)
        #expect(day.fat == 12 && day.carbohydrates == 40)
    }

    @Test("The day adds up each measure from the records that carry it")
    func totals() {
        let entries = [
            meal("Oats", .breakfast, kcal: 350, protein: 12, carbs: 55, fat: 8, hour: 8),
            meal("Chicken bowl", .lunch, kcal: 620, protein: 45, carbs: 60, fat: 18),
            meal("Water", .drink, water: 500, hour: 15),
            meal("Protein shake", .custom, protein: 25, hour: 17),
        ]
        let target = NutritionTarget(
            energyKilocalories: 2200,
            proteinGrams: 120,
            carbohydrateGrams: 250,
            fatGrams: 70,
            waterMilliliters: 2000
        )
        let day = NutritionLedger.day(containing: at(0), entries: entries, target: target, calendar: utc)
        #expect(day.energyConsumed == 970 && day.energyRemaining == 1230)
        #expect(day.protein == 82 && day.carbohydrates == 115 && day.fat == 26 && day.water == 500)
        #expect(!target.isEmpty && NutritionTarget().isEmpty && !NutritionTarget(fatGrams: 60).isEmpty)
    }

    @Test("Records are grouped by meal in the order of a day, and custom meals keep their own names")
    func mealGroups() {
        var shake = meal("Shake", .custom, kcal: 200, hour: 17)
        shake.customMealName = "Post-run"
        var second = meal("Banana", .custom, kcal: 100, hour: 18)
        second.customMealName = "Post-run"
        let entries = [
            meal("Pasta", .dinner, kcal: 700, hour: 19),
            shake,
            meal("Toast", .breakfast, kcal: 200, hour: 8),
            second,
            meal("Tea", .snack, hour: 16)
        ]
        let day = NutritionLedger.day(containing: at(0), entries: entries, target: nil, calendar: utc)
        #expect(day.meals.map(\.title) == ["Breakfast", "Dinner", "Snack", "Post-run"])
        #expect(day.meals.last?.energy == 300)
        #expect(day.meals.first { $0.kind == .snack }?.energy == nil, "a meal with no calories recorded has no total, not zero")
        #expect(MealKind.allCases.contains(.custom) && MealKind.custom.title == "Custom")
        #expect(shake.mealTitle == "Post-run" && shake.displayName == "Shake")
        #expect(meal("", .breakfast).displayName == "Breakfast")
    }

    @Test("A meal can be edited, deleted, and deliberately logged again straight away")
    func editDeleteDuplicate() throws {
        var book = NutritionBook()
        let toast = meal("Toast", .breakfast, kcal: 180, hour: 8)
        try book.save(toast)
        var edited = toast
        edited.energyKilocalories = 210
        edited.servingSize = "2 slices"
        edited.notes = "with butter"
        try book.save(edited)
        #expect(book.entries.count == 1)
        #expect(book.entries[0].servingSize == "2 slices" && book.entries[0].notes == "with butter" && book.entries[0]
            .energyKilocalories == 210)

        // The same thing typed again a few seconds later is a slip; "log again" is a choice.
        #expect(throws: NutritionError.duplicate) {
            try book.save(NutritionEntry(
                ownerID: me,
                name: "Toast",
                meal: .breakfast,
                energyKilocalories: 210,
                consumedAt: at(0, 8),
                createdAt: at(0, 8).addingTimeInterval(20)
            ))
        }
        let copy = edited.duplicated(at: at(0, 8).addingTimeInterval(30), now: at(0, 8).addingTimeInterval(30))
        try book.save(copy)
        #expect(book.entries.count == 2)
        #expect(copy.id != toast.id && copy.copiedFromID == toast.id && copy.provenance == .manual)
        #expect(copy.servingSize == "2 slices" && copy.energyKilocalories == 210)

        try book.delete(id: toast.id, owner: me)
        #expect(book.entries.map(\.id) == [copy.id])
        #expect(throws: NutritionError.notFound) { try book.delete(id: copy.id, owner: UserID()) }
    }

    @Test("Saved meals are per account, most used first, and log as new records with the amounts given")
    func savedMeals() async throws {
        let repository = InMemoryNutritionRepository()
        let other = UserID()
        var oats = SavedMeal(from: meal("Oats", .breakfast, kcal: 350, protein: 12, hour: 8), now: at(0))
        let shake = SavedMeal(ownerID: me, name: "Shake", meal: .snack, proteinGrams: 25, createdAt: at(0))
        await repository.save(oats)
        await repository.save(shake)
        #expect(await repository.savedMeals(for: other).isEmpty)
        oats.timesLogged = 3
        oats.lastLoggedAt = at(1)
        await repository.save(oats)
        #expect(await repository.savedMeals(for: me).map(\.name) == ["Oats", "Shake"])
        let logged = oats.entry(at: at(2, 8), now: at(2, 8))
        try await repository.save(logged)
        try await repository.save(oats.entry(at: at(2, 8), now: at(2, 8)))
        #expect(
            await repository.entries(for: me, in: DateInterval(start: at(2, 0), end: at(3, 0))).count == 2,
            "logging a saved meal twice is allowed"
        )
        #expect(logged.energyKilocalories == 350 && logged.fatGrams == nil, "what was never entered is not filled in")
        await repository.deleteSavedMeal(id: shake.id, owner: other)
        #expect(await repository.savedMeals(for: me).count == 2, "another account can't delete it")
        await repository.deleteSavedMeal(id: shake.id, owner: me)
        #expect(await repository.savedMeals(for: me).map(\.name) == ["Oats"])
    }

    @Test("Calorie tracking can be switched off without losing meals, protein or water")
    func caloriesOff() async {
        let repository = InMemoryNutritionRepository()
        #expect(await repository.settings(for: me) == NutritionSettings())
        #expect(await repository.isInUse(by: me) == false)
        await repository.setSettings(NutritionSettings(isEnabled: true, tracksCalories: false), for: me)
        #expect(await repository.isInUse(by: me), "turning nutrition on is enough to use it")
        #expect(await repository.settings(for: UserID()).isEnabled == false)
        let entries = [meal("Bowl", kcal: 600, protein: 40), meal("Water", .drink, water: 400, hour: 14)]
        let target = NutritionTarget(energyKilocalories: 2000, proteinGrams: 100)
        let settings = await repository.settings(for: me)
        let day = NutritionLedger.day(containing: at(0), entries: entries, target: target, settings: settings, calendar: utc)
        #expect(day.energyRemaining == nil && day.target?.energyKilocalories == nil)
        #expect(day.protein == 40 && day.water == 400 && day.target?.proteinGrams == 100 && day.entries.count == 2)
    }

    @Test("Food logged here and food from Apple Health are told apart, and Health can be left out of the totals")
    func doubleCounting() {
        let entries = [
            meal("Sandwich", kcal: 450),
            meal("Sandwich (another app)", kcal: 450, hour: 12.2, from: .appleHealth(sampleID: "h1")),
            meal("Apple", .snack, kcal: 90, hour: 16, from: .appleHealth(sampleID: "h2")),
        ]
        let target = NutritionTarget(energyKilocalories: 2000)
        let all = NutritionLedger.day(containing: at(0), entries: entries, target: target, settings: NutritionSettings(), calendar: utc)
        #expect(all.energyLoggedHere == 450 && all.energyFromHealth == 540 && all.mayCountTwice)
        #expect(all.energyConsumed == 990)
        let mine = NutritionLedger.day(
            containing: at(0), entries: entries, target: target, settings: NutritionSettings(includesHealthRecords: false), calendar: utc
        )
        #expect(mine.energyConsumed == 450 && mine.energyRemaining == 1550 && !mine.mayCountTwice)
        let onlyHealth = NutritionLedger.day(containing: at(0), entries: Array(entries.dropFirst()), target: target, calendar: utc)
        #expect(!onlyHealth.mayCountTwice && onlyHealth.energyLoggedHere == nil)
    }

    @Test("An estimated record says so, and older files without the new fields still read")
    func estimatesAndOldFiles() throws {
        var guess = meal("Restaurant curry", .dinner, kcal: 800, hour: 19)
        guess.isEstimate = true
        let day = NutritionLedger.day(containing: at(0), entries: [guess, meal("Rice", kcal: 200)], target: nil, calendar: utc)
        #expect(day.includesEstimates)
        let json = #"{"entries":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","ownerID":"00000000-0000-4000-8000-000000000001","name":"Toast","meal":"breakfast","energyKilocalories":180,"consumedAt":0,"provenance":{"manual":{}},"createdAt":0,"updatedAt":0}],"targets":{}}"#
        let old = try JSONDecoder().decode(NutritionBook.self, from: Data(json.utf8))
        #expect(old.entries.first?.carbohydrateGrams == nil && old.entries.first?.isEstimate == nil)
        #expect(old.savedMeals == nil && old.settings(for: me) == NutritionSettings())
    }
}

@Suite("Energy estimate")
struct EnergyEstimateTests {
    private func profile(
        _ sex: EstimateSex? = .female,
        height: Double? = 165,
        birthYear: Int? = 1996,
        activity: ActivityLevel? = .light,
        band: AgeBand? = .adult
    ) -> HealthProfile {
        HealthProfile(heightCentimeters: height, ageBand: band, birthYear: birthYear, activityLevel: activity, sex: sex)
    }

    private func estimate(
        _ profile: HealthProfile,
        kilograms: Double? = 70,
        _ direction: WeightDirection = .maintain
    ) -> Result<EnergyEstimate, EnergyEstimateUnavailable> {
        EnergyEstimator.estimate(profile: profile, kilograms: kilograms, direction: direction, now: at(0), calendar: utc)
    }

    @Test("Resting energy follows the Mifflin-St Jeor equation")
    func equation() throws {
        // 10 x 70 + 6.25 x 165 - 5 x 30 - 161 = 1420.25; x 1.375 = 1952.8
        let female = try estimate(profile()).get()
        #expect(abs(female.restingKilocalories - 1420.25) < 0.001)
        #expect(abs(female.maintenanceKilocalories - 1952.84375) < 0.001)
        #expect(female.suggestedKilocalories == 1950 && !female.usedMidpoint)
        let male = try estimate(profile(.male)).get()
        #expect(abs(male.restingKilocalories - 1586.25) < 0.001)
        let unspecified = try estimate(profile(.unspecified)).get()
        #expect(abs(unspecified.restingKilocalories - 1503.25) < 0.001 && unspecified.usedMidpoint)
        #expect(try estimate(profile(nil)).get().usedMidpoint)
        #expect(EnergyEstimate.method.contains("Mifflin-St Jeor"))
        #expect(EnergyEstimate.limitations.count >= 3)
    }

    @Test("A weight-loss suggestion is modest and never below resting energy; a gain suggestion is small")
    func guardrails() throws {
        let lose = try estimate(profile(), .lose).get()
        // A fifth of 1952.8 is 390.6, less than 500: 1562.3, rounded to 1550.
        #expect(lose.suggestedKilocalories == 1550)
        #expect(lose.suggestedKilocalories >= (lose.restingKilocalories / 50).rounded(.down) * 50)
        let sedentary = try estimate(profile(activity: .sedentary), kilograms: 50, .lose).get()
        #expect(sedentary.suggestedKilocalories >= 1200, "never below the floor")
        #expect(sedentary.suggestedKilocalories >= (sedentary.restingKilocalories / 50).rounded() * 50 - 25, "never below resting energy")
        let large = try estimate(profile(.male, height: 190, activity: .veryActive), kilograms: 130, .lose).get()
        #expect(large.maintenanceKilocalories - large.suggestedKilocalories <= 525, "the deficit is capped at 500")
        let gain = try estimate(profile(), .gain).get()
        #expect(gain.suggestedKilocalories == 2150, "a tenth of maintenance, under the 300 cap")
        let bigGain = try estimate(profile(.male, height: 190, activity: .veryActive), kilograms: 100, .gain).get()
        #expect(bigGain.suggestedKilocalories - bigGain.maintenanceKilocalories <= 325, "the surplus is capped at 300")
    }

    @Test("No estimate for minors, for anyone who hasn't said, or when a detail is missing")
    func unavailable() {
        #expect(estimate(profile(band: .minor)) == .failure(.adultsOnly))
        #expect(estimate(profile(band: .undisclosed)) == .failure(.adultsOnly))
        #expect(estimate(profile(band: nil)) == .failure(.adultsOnly))
        #expect(estimate(profile(birthYear: 2012)) == .failure(.adultsOnly))
        #expect(estimate(profile(birthYear: nil)) == .failure(.missingAge))
        #expect(estimate(profile(height: nil)) == .failure(.missingHeight))
        #expect(estimate(profile(), kilograms: nil) == .failure(.missingWeight))
        #expect(estimate(profile(activity: nil)) == .failure(.missingActivity))
        #expect(estimate(profile(birthYear: 1920)) == .failure(.outOfRange))
        for reason in [EnergyEstimateUnavailable.adultsOnly, .missingAge, .outOfRange] {
            #expect(reason.errorDescription?.isEmpty == false)
        }
    }
}
