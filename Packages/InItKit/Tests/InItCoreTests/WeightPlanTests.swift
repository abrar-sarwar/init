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
private func at(_ day: Int, _ hour: Double = 8) -> Date {
    Date(timeIntervalSince1970: 1_791_158_400).addingTimeInterval(Double(day) * 86_400 + hour * 3600)
}

private let me = UserID()

private func weight(
    _ kilograms: Double,
    day: Int,
    hour: Double = 8,
    from provenance: MeasurementProvenance = .manual
) -> WeightMeasurement {
    WeightMeasurement(ownerID: me, kilograms: kilograms, measuredAt: at(day, hour), provenance: provenance, createdAt: at(day, hour))
}

@Suite("Units")
struct BodyUnitTests {
    @Test("Kilograms and pounds convert both ways without drifting")
    func weightConversion() {
        #expect(abs(WeightUnit.pounds.value(fromKilograms: 70) - 154.3236) < 0.001)
        #expect(abs(WeightUnit.pounds.kilograms(from: 154.3236) - 70) < 0.001)
        #expect(WeightUnit.kilograms.value(fromKilograms: 70) == 70)
        for kilograms in [45.0, 61.2, 88.8, 120.5] {
            let there = WeightUnit.pounds.value(fromKilograms: kilograms)
            #expect(abs(WeightUnit.pounds.kilograms(from: there) - kilograms) < 0.000_001)
        }
        #expect(WeightUnit.kilograms.format(kilograms: 72.44) == "72.4 kg")
        #expect(WeightUnit.pounds.format(kilograms: 72.44) == "159.7 lb")
    }

    @Test("Centimetres and feet-and-inches convert both ways, rounding to the nearest inch")
    func heightConversion() {
        #expect(BodyUnits.feetInches(fromCentimeters: 175) == FeetInches(feet: 5, inches: 9))
        #expect(BodyUnits.feetInches(fromCentimeters: 182.5) == FeetInches(feet: 6, inches: 0), "5 ft 11.85 in rounds up to 6 ft 0 in")
        #expect(abs(BodyUnits.centimeters(feet: 5, inches: 9) - 175.26) < 0.001)
        #expect(BodyUnits.formatHeight(centimeters: 175, unit: .centimeters) == "175 cm")
        #expect(BodyUnits.formatHeight(centimeters: 175, unit: .feetAndInches) == "5 ft 9 in")
    }

    @Test("Typed numbers accept a comma, and nonsense is not a number")
    func parsing() {
        #expect(BodyUnits.parse("72,5") == 72.5)
        #expect(BodyUnits.parse(" 160 ") == 160)
        #expect(BodyUnits.parse("") == nil)
        #expect(BodyUnits.parse("heavy") == nil)
        #expect(BodyUnits.defaults(for: Locale(identifier: "en_US")).weight == .pounds)
        #expect(BodyUnits.defaults(for: Locale(identifier: "de_DE")).height == .centimeters)
    }
}

@Suite("Weight goals")
struct WeightPlanTests {
    private func issues(
        _ direction: WeightDirection,
        current: Double?,
        goal: Double?,
        height: Double? = nil,
        mode: WeightPlan.Mode = .weightTarget
    ) -> [WeightPlanIssue] {
        WeightPlanRules.issues(direction: direction, mode: mode, currentKilograms: current, goalKilograms: goal, heightCentimeters: height)
    }

    @Test("The goal has to agree with the direction")
    func direction() {
        #expect(issues(.lose, current: 80, goal: 74).isEmpty)
        #expect(issues(.lose, current: 80, goal: 80) == [.goalNotBelowCurrent])
        #expect(issues(.lose, current: 80, goal: 85) == [.goalNotBelowCurrent])
        #expect(issues(.gain, current: 60, goal: 65).isEmpty)
        #expect(issues(.gain, current: 60, goal: 58) == [.goalNotAboveCurrent])
        #expect(issues(.maintain, current: 70, goal: nil).isEmpty)
        #expect(issues(.lose, current: nil, goal: 70) == [.missingCurrentWeight])
        #expect(issues(.lose, current: 80, goal: nil) == [.missingGoalWeight])
    }

    @Test("Slipped decimals and wrong units are caught")
    func plausibility() {
        #expect(issues(.lose, current: 800, goal: 70) == [.implausibleWeight])
        #expect(issues(.gain, current: 60, goal: 650) == [.implausibleWeight])
        #expect(issues(.lose, current: 80, goal: 74, height: 17.5) == [.implausibleHeight])
    }

    @Test("A target below the healthy range for a height is refused, with the lowest that can be set")
    func unsafeTargets() throws {
        // 170 cm: a body-mass index of 18.5 is 53.5 kg.
        let floor = WeightPlanRules.minimumHealthyKilograms(heightCentimeters: 170)
        #expect(abs(floor - 53.465) < 0.01)
        #expect(issues(.lose, current: 65, goal: 55, height: 170).isEmpty)
        #expect(issues(.lose, current: 65, goal: 50, height: 170) == [.goalBelowHealthyRange(minimumKilograms: floor)])
        #expect(issues(.lose, current: 52, goal: 50, height: 170) == [.alreadyBelowHealthyRange])
        // With a height to judge by, a long way to go is fine as long as it ends in the healthy range.
        #expect(issues(.lose, current: 130, goal: 75, height: 180).isEmpty)
        // Without one, a single plan covers at most a quarter of current weight.
        #expect(issues(.lose, current: 100, goal: 76).isEmpty)
        #expect(issues(.lose, current: 100, goal: 70) == [.changeTooLarge(limitKilograms: 75)])
        #expect(issues(.gain, current: 60, goal: 80) == [.changeTooLarge(limitKilograms: 75)])
        for issue in [
            WeightPlanIssue.goalBelowHealthyRange(minimumKilograms: floor),
            .alreadyBelowHealthyRange,
            .changeTooLarge(limitKilograms: 75)
        ] {
            let message = try #require(issue.errorDescription)
            #expect(!message.lowercased().contains("fail"))
        }
    }

    @Test("Anyone who hasn't said they are an adult gets healthy habits: no weight target at all")
    func minors() {
        #expect(WeightPlanRules.mode(for: .adult) == .weightTarget)
        #expect(WeightPlanRules.mode(for: .minor) == .healthyHabits)
        #expect(WeightPlanRules.mode(for: .undisclosed) == .healthyHabits)
        #expect(WeightPlanRules.mode(for: nil) == .healthyHabits)
        #expect(issues(.lose, current: nil, goal: nil, mode: .healthyHabits).isEmpty)
        #expect(issues(.lose, current: 60, goal: 55, mode: .healthyHabits) == [.weightTargetsUnavailable])
        var profile = HealthProfile(ageBand: .adult, birthYear: 2012)
        #expect(profile.isConfirmedAdult(asOf: at(0), calendar: utc) == false, "a birth year that says otherwise wins")
        profile.birthYear = 1996
        #expect(profile.isConfirmedAdult(asOf: at(0), calendar: utc))
        #expect(profile.age(asOf: at(0), calendar: utc) == 30)
    }

    @Test("Progress is the distance covered from start to goal, and a reading the other way is zero, not negative")
    func progress() {
        let plan = WeightPlan(
            goalID: GoalID(),
            ownerID: me,
            direction: .lose,
            mode: .weightTarget,
            startKilograms: 80,
            goalKilograms: 72,
            createdAt: at(0)
        )
        let none = WeightHistory.progress(plan: plan, measurements: [], now: at(30))
        #expect(none.latest == nil && none.fraction == nil && none.changeFromStart == nil, "no reading is not a reading of zero")
        let midway = WeightHistory.progress(plan: plan, measurements: [weight(80, day: 0), weight(76, day: 20)], now: at(30))
        #expect(midway.fraction == 0.5)
        #expect(midway.changeFromStart == -4)
        #expect(midway.remainingKilograms == 4)
        let up = WeightHistory.progress(plan: plan, measurements: [weight(81.5, day: 3)], now: at(30))
        #expect(up.fraction == 0)
        let past = WeightHistory.progress(plan: plan, measurements: [weight(71, day: 40)], now: at(41))
        #expect(past.fraction == 1 && past.remainingKilograms == 0)
        let someoneElse = WeightMeasurement(ownerID: UserID(), kilograms: 60, measuredAt: at(5), createdAt: at(5))
        #expect(WeightHistory.progress(plan: plan, measurements: [someoneElse], now: at(30)).latest == nil)

        let steady = WeightPlan(
            goalID: GoalID(),
            ownerID: me,
            direction: .maintain,
            mode: .weightTarget,
            startKilograms: 70,
            goalKilograms: 70,
            createdAt: at(0)
        )
        #expect(WeightPlanRules.maintenanceBand(around: 70) == 1.4)
        #expect(WeightHistory.progress(plan: steady, measurements: [weight(71.2, day: 9)], now: at(10)).isHoldingSteady == true)
        #expect(WeightHistory.progress(plan: steady, measurements: [weight(72.5, day: 9)], now: at(10)).isHoldingSteady == false)
        #expect(WeightHistory.progress(plan: steady, measurements: [weight(71.2, day: 9)], now: at(10)).fraction == nil)

        let habits = WeightPlan(goalID: GoalID(), ownerID: me, direction: .lose, mode: .healthyHabits, createdAt: at(0))
        let habitProgress = WeightHistory.progress(plan: habits, measurements: [weight(60, day: 1)], now: at(2))
        #expect(habitProgress.goalKilograms == nil && habitProgress.fraction == nil && habitProgress.remainingKilograms == nil)
    }

    @Test("History is averaged by day, week and month; a period with no reading has no point")
    func history() {
        let readings = [
            weight(80.0, day: 0, hour: 7), weight(80.6, day: 0, hour: 21), // one day, two readings
            weight(79.8, day: 2),
            weight(79.0, day: 9), // the following week
            // nothing in week three
            weight(78.0, day: 23),
        ]
        let daily = WeightHistory.dailyValues(readings, calendar: utc)
        #expect(daily.count == 4)
        #expect(abs(daily[0].kilograms - 80.3) < 0.0001, "weighing twice in a day is one point")
        let weekly = WeightHistory.weeklyAverages(readings, calendar: utc)
        #expect(weekly.map(\.date) == [at(0, 0), at(7, 0), at(21, 0)], "the empty week is a gap, not a zero")
        #expect(abs(weekly[0].kilograms - 80.05) < 0.0001)
        #expect(weekly[0].days == 2)
        #expect(WeightHistory.monthlyAverages(readings, calendar: utc).count == 1)
        #expect(WeightHistory.points(readings, range: .daily, calendar: utc, now: at(24)).count == 4)
        #expect(WeightHistory.points(readings, range: .daily, calendar: utc, now: at(60)).isEmpty, "all older than 30 days")
        #expect(WeightHistory.points(readings, range: .allTime, calendar: utc, now: at(60)).count == 4)
        #expect(WeightHistory.points(readings, range: .weekly, calendar: utc, now: at(8)).count == 1, "readings after now are not plotted")
        #expect(WeightHistory.points([], range: .monthly, calendar: utc, now: at(24)).isEmpty)
    }

    @Test("A weekly trend needs two weeks with readings, and compares averages rather than single days")
    func trend() throws {
        #expect(WeightHistory.weeklyTrend([weight(80, day: 0), weight(79.5, day: 3)], calendar: utc, now: at(6)) == nil)
        let readings = [weight(80, day: 0), weight(79, day: 2), weight(79.4, day: 8), weight(81, day: 9), weight(78.6, day: 10)]
        let trend = try #require(WeightHistory.weeklyTrend(readings, calendar: utc, now: at(12)))
        #expect(abs(trend.previousAverage - 79.5) < 0.0001)
        #expect(abs(trend.currentAverage - 79.6667) < 0.001)
        #expect(abs(trend.change - 0.1667) < 0.001, "one high day barely moves the week")
    }

    @Test("Check-in history marks the weeks that had one and leaves the others blank")
    func checkIns() {
        let goal = Goal(ownerID: me, title: "Lose weight", category: .wellness, target: .completion(cadence: .weekly), createdAt: at(0, 0))
        let entries = [0, 15].map { ProgressEntry(goalID: goal.id, value: 1, recordedAt: at($0)) }
        let weeks = WeightHistory.checkInWeeks(entries: entries, since: goal.startDate, calendar: utc, now: at(23))
        #expect(weeks.map(\.checkedIn) == [false, true, false, true], "newest first: this week, then back to the first")
        #expect(weeks.first?.isCurrent == true)
        #expect(weeks.count == 4, "nothing from before the plan began")
    }
}

@Suite("Body measurement records")
struct HealthRecordsTests {
    @Test("Readings are validated, edited and deleted; another account's are untouchable")
    func manualReadings() throws {
        var book = HealthRecordsBook()
        let first = weight(80, day: 0)
        try book.save(first, now: at(1))
        #expect(throws: HealthRecordError.implausibleWeight) { try book.save(weight(8, day: 0), now: at(1)) }
        #expect(throws: HealthRecordError.futureDate) { try book.save(weight(80, day: 5), now: at(1)) }
        var corrected = first
        corrected.kilograms = 79.4
        try book.save(corrected, now: at(1))
        #expect(book.measurements(for: me).map(\.kilograms) == [79.4])
        #expect(throws: HealthRecordError.notFound) { try book.delete(id: first.id, owner: UserID()) }
        try book.delete(id: first.id, owner: me)
        #expect(book.measurements(for: me).isEmpty)
        #expect(book.measurements(for: UserID()).isEmpty)
    }

    @Test("Apple Health readings are imported once, not on top of the same weigh-in typed here, and stay removed once removed")
    func healthImport() throws {
        var book = HealthRecordsBook()
        try book.save(weight(80.0, day: 0), now: at(10))
        let incoming = [
            weight(80.02, day: 0, hour: 9, from: .appleHealth(sampleID: "a")), // the weigh-in already typed here
            weight(79.5, day: 3, from: .appleHealth(sampleID: "b")),
            weight(79.1, day: 6, from: .appleHealth(sampleID: "c")),
            WeightMeasurement(
                ownerID: UserID(),
                kilograms: 60,
                measuredAt: at(1),
                provenance: .appleHealth(sampleID: "x"),
                createdAt: at(1)
            ),
            weight(79, day: 7), // not a Health reading at all
        ]
        #expect(book.importHealth(incoming, for: me, calendar: utc, now: at(10)) == 2)
        #expect(book.importHealth(incoming, for: me, calendar: utc, now: at(11)) == 0, "a second read adds nothing")
        #expect(book.measurements(for: me).count == 3)
        #expect(book.lastHealthImport[me.description] == at(11))
        let imported = try #require(book.measurements(for: me).first { $0.provenance == .appleHealth(sampleID: "b") })
        var edited = imported
        edited.kilograms = 70
        #expect(throws: HealthRecordError.notEditable) { try book.save(edited, now: at(11)) }
        try book.delete(id: imported.id, owner: me)
        #expect(book.importHealth(incoming, for: me, calendar: utc, now: at(12)) == 0, "a removed reading is not brought back")
        #expect(book.measurements(for: me).count == 2)
        #expect(book.measurements(for: me).map(\.provenance.label).sorted() == ["Entered by you", "From Apple Health"])
    }

    @Test("Plans and profiles are per account and read back from an older file")
    func plansAndProfiles() async throws {
        let repository = InMemoryHealthRecordsRepository()
        let other = UserID()
        let goalID = GoalID()
        await repository.save(WeightPlan(
            goalID: goalID,
            ownerID: me,
            direction: .lose,
            mode: .weightTarget,
            startKilograms: 80,
            goalKilograms: 75,
            createdAt: at(0)
        ))
        await repository.save(WeightPlan(goalID: goalID, ownerID: other, direction: .gain, mode: .weightTarget, createdAt: at(0)))
        #expect(await repository.plan(for: goalID)?.direction == .lose, "someone else can't overwrite a plan")
        #expect(await repository.plans(for: other).isEmpty)
        await repository.setProfile(HealthProfile(weightUnit: .pounds, heightUnit: .feetAndInches, heightCentimeters: 175), for: me)
        #expect(await repository.profile(for: me)?.weightUnit == .pounds)
        #expect(await repository.profile(for: other) == nil)
        let old = try JSONDecoder().decode(HealthRecordsBook.self, from: Data(#"{"measurements":[]}"#.utf8))
        #expect(old.plans.isEmpty && old.profiles.isEmpty && old.hiddenSamples.isEmpty)
    }

    @Test("Without Apple Health access the reader gives nothing, and manual records carry on")
    func unavailableHealth() async throws {
        let reader = ScriptedBodyMeasurementReader(authorization: .unavailable(reason: "Health data isn't available on this device."))
        await #expect(throws: TrackingError.notAuthorized) {
            _ = try await reader.weights(for: me, in: DateInterval(start: at(0), end: at(10)), now: at(10))
        }
        #expect(await reader.requestAuthorization() == .unavailable(reason: "Health data isn't available on this device."))
        let repository = InMemoryHealthRecordsRepository()
        try await repository.save(weight(80, day: 0), now: at(1))
        #expect(await repository.measurements(for: me).count == 1)
        #expect(await repository.lastHealthImport(for: me) == nil)

        let connected = ScriptedBodyMeasurementReader(
            weights: [weight(79, day: 2, from: .appleHealth(sampleID: "s"))],
            heightCentimeters: 172
        )
        #expect(await connected.authorization() == .notDetermined)
        #expect(await connected.requestAuthorization() == .requested)
        #expect(try await connected.latestHeightCentimeters() == 172)
        #expect(try await connected.weights(for: me, in: DateInterval(start: at(0), end: at(10)), now: at(10)).count == 1)
        #expect(await connected.requests == 1)
    }
}
