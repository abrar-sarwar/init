import Foundation
import InItFixtures
import Testing
@testable import InItCore

private func utc(_ identifier: String = "UTC") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: identifier)!
    calendar.firstWeekday = 2
    return calendar
}

// MARK: Activity rings

@Suite("Activity rings")
struct ActivityRingTests {
    private let calendar = utc()
    private var now: Date {
        DevelopmentFixtures.referenceDate
    }

    private func day(
        _ move: Double,
        _ exercise: Double,
        _ stand: Double,
        offset: Int = 1,
        goals: (Double, Double, Double) = (500, 30, 12)
    ) -> ActivityRingDay {
        ActivityRingDay(
            day: calendar.startOfDay(for: now.addingTimeInterval(Double(-offset) * 86_400)),
            move: ActivityRingProgress(value: move, goal: goals.0),
            exercise: ActivityRingProgress(value: exercise, goal: goals.1),
            stand: ActivityRingProgress(value: stand, goal: goals.2)
        )
    }

    @Test("A day closes all rings only when every ring that has a goal is closed")
    func allClosed() {
        #expect(day(500, 30, 12).allClosed)
        #expect(!day(499, 30, 12).allClosed)
        #expect(day(520, 45, 14).closedCount == 3)
        // A ring without a goal is not measured; it neither blocks nor counts.
        #expect(day(600, 31, 0, goals: (500, 30, 0)).allClosed)
        #expect(!day(0, 0, 0, goals: (0, 0, 0)).allClosed, "no goals at all is no data, not a closed day")
    }

    @Test("Events carry the ratio per ring and a derived closed-all value, one per day")
    func events() {
        let days = [day(250, 30, 6, offset: 2), day(500, 30, 12, offset: 1)]
        let move = ActivityRingEvents.events(from: days, source: .healthRingMove, now: now, calendar: calendar)
        #expect(move.map(\.measurement) == [0.5, 1])
        #expect(move.allSatisfy { $0.unit == .ratio && $0.evidence == .deviceCorroborated })
        let closed = ActivityRingEvents.events(from: days, source: .healthRingsClosed, now: now, calendar: calendar)
        #expect(closed.map(\.measurement) == [0, 1], "an open day is a real 0, not a gap")
        let again = ActivityRingEvents.events(from: days, source: .healthRingsClosed, now: now, calendar: calendar)
        #expect(
            closed.map(\.id) == again.map(\.id) && closed.map(\.dedupKey) == again.map(\.dedupKey),
            "stable, so re-reading adds nothing"
        )
    }

    @Test("A missing summary produces no event, and a ring with no goal produces none for that ring")
    func missingIsNotZero() {
        #expect(ActivityRingEvents.events(from: [], source: .healthRingsClosed, now: now, calendar: calendar).isEmpty)
        let noStandGoal = day(500, 30, 0, goals: (500, 30, 0))
        #expect(ActivityRingEvents.events(from: [noStandGoal], source: .healthRingStand, now: now, calendar: calendar).isEmpty)
    }

    @Test("Closing the rings completes a yes/no goal once per day; an open day completes nothing")
    func completesGoal() {
        let goal = Goal(
            ownerID: UserID(), title: "Close my rings", category: .fitness, target: .completion(cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthRingsClosed, createdAt: now.addingTimeInterval(-5 * 86_400)
        )
        #expect(TrackingImporter.isSuitable(.healthRingsClosed, for: goal))
        let events = ActivityRingEvents.events(
            from: [day(500, 30, 12, offset: 2), day(100, 5, 2, offset: 1)], source: .healthRingsClosed, now: now, calendar: calendar
        )
        let entries = TrackingImporter.entries(from: events, for: goal, now: now, calendar: calendar)
        #expect(entries.count == 1 && entries[0].value == 1)
    }

    @Test("Registry: energy and stand rings stay personal, exercise and closed-all may add to a shared total, none can be ranked")
    func sharing() {
        #expect(TrackingRegistry.sharing(of: .healthRingMove) == .personalOnly)
        #expect(TrackingRegistry.sharing(of: .healthRingStand) == .personalOnly)
        #expect(TrackingRegistry.sharing(of: .healthRingExercise) == .collectiveOnly)
        #expect(TrackingRegistry.sharing(of: .healthRingsClosed) == .collectiveOnly)
        for source in ActivityRingEvents.ringSources + [.healthRingsClosed] {
            #expect(!TrackingRegistry.isCompetitiveEligible(source))
            #expect(TrackingSource.source(source) != nil)
        }
    }
}

// MARK: Sleep

@Suite("Sleep consistency and weekly trend")
struct SleepAnalysisTests {
    private func night(_ calendar: Calendar, wakeDay: DateComponents, bed: (Int, Int), wake: (Int, Int), hours: Double) -> TrackingEvent {
        // Bedtime is on the evening before the wake day.
        let wakeStart = calendar.date(from: wakeDay)!
        let prior = calendar.date(byAdding: .day, value: -1, to: wakeStart)!
        let bedtime = calendar.date(bySettingHour: bed.0, minute: bed.1, second: 0, of: bed.0 >= 12 ? prior : wakeStart)!
        let wakeTime = calendar.date(bySettingHour: wake.0, minute: wake.1, second: 0, of: wakeStart)!
        return TrackingEvent(
            sourceID: .healthSleep, dedupKey: "night-\(Int(wakeStart.timeIntervalSince1970))", measurement: hours * 3600, unit: .seconds,
            timestamp: wakeTime, periodStart: bedtime, periodEnd: wakeTime, evidence: .deviceCorroborated
        )
    }

    private func routine(
        _ calendar: Calendar,
        from start: DateComponents,
        nights: Int,
        bed: (Int, Int),
        wake: (Int, Int),
        hours: Double,
        jitter: [Int] = [0]
    ) -> [TrackingEvent] {
        let first = calendar.date(from: start)!
        return (0 ..< nights).map { index in
            let date = calendar.date(byAdding: .day, value: index, to: first)!
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let shift = jitter[index % jitter.count]
            return night(
                calendar, wakeDay: parts, bed: (bed.0, bed.1), wake: (wake.0, wake.1 + shift), hours: hours
            )
        }
    }

    @Test("A steady routine reads as steady; a shifting one does not; too few nights says nothing")
    func levels() throws {
        let calendar = utc()
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 20, hour: 12)))
        let steady = SleepAnalysis.nights(
            from: routine(
                calendar,
                from: DateComponents(year: 2026, month: 6, day: 6),
                nights: 14,
                bed: (23, 0),
                wake: (6, 30),
                hours: 7.5,
                jitter: [0, 10, -10, 5]
            ),
            calendar: calendar
        )
        #expect(SleepAnalysis.consistency(nights: steady, asOf: now, calendar: calendar)?.level == .steady)
        // Wake times wander by hours and lengths with them.
        var varied: [TrackingEvent] = []
        for (index, wake) in [5, 10, 7, 11, 6, 12, 8].enumerated() {
            let parts = DateComponents(year: 2026, month: 6, day: 10 + index)
            varied.append(night(calendar, wakeDay: parts, bed: (wake < 8 ? 22 : 2, 0), wake: (wake, 0), hours: Double(wake) / 1.5))
        }
        let variedNights = SleepAnalysis.nights(from: varied, calendar: calendar)
        #expect(SleepAnalysis.consistency(nights: variedNights, asOf: now, calendar: calendar)?.level == .varied)
        #expect(SleepAnalysis.consistency(nights: Array(steady.prefix(3)), asOf: now, calendar: calendar) == nil)
    }

    @Test("Bedtimes either side of midnight are close together, not a day apart")
    func midnightWrap() {
        #expect(SleepAnalysis.circularSpreadMinutes([23 * 60 + 50, 10]) < 15)
        #expect(SleepAnalysis.circularSpreadMinutes([23 * 60 + 50, 23 * 60 + 50, 23 * 60 + 50]) < 0.001)
        #expect(SleepAnalysis.circularSpreadMinutes([0, 12 * 60]) > 100)
    }

    @Test("A daylight-saving change does not make the same clock-time routine look irregular")
    func daylightSaving() throws {
        let calendar = utc("America/New_York")
        // US clocks went forward on 2026-03-08, in the middle of this run of identical routines.
        let events = routine(calendar, from: DateComponents(year: 2026, month: 3, day: 3), nights: 10, bed: (23, 0), wake: (7, 0), hours: 8)
        let nights = SleepAnalysis.nights(from: events, calendar: calendar)
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 12)))
        let result = SleepAnalysis.consistency(nights: nights, asOf: now, calendar: calendar)
        #expect(result?.level == .steady)
        #expect((result?.bedtimeSpreadMinutes ?? 99) < 1 && (result?.wakeSpreadMinutes ?? 99) < 1)
    }

    @Test("Weekly trend compares seven nights with the seven before, by calendar day")
    func weeklyTrend() throws {
        let calendar = utc()
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 20, hour: 12)))
        let previous = routine(
            calendar,
            from: DateComponents(year: 2026, month: 6, day: 7),
            nights: 7,
            bed: (23, 0),
            wake: (6, 0),
            hours: 7
        )
        let current = routine(
            calendar,
            from: DateComponents(year: 2026, month: 6, day: 14),
            nights: 7,
            bed: (22, 0),
            wake: (6, 0),
            hours: 8
        )
        let nights = SleepAnalysis.nights(from: previous + current, calendar: calendar)
        let trend = SleepAnalysis.weeklyTrend(nights: nights, asOf: now, calendar: calendar)
        #expect(trend?.direction == .longer)
        #expect(trend?.currentNights == 7 && trend?.previousNights == 7)
        #expect(abs((trend?.difference ?? 0) - 3600) < 1)
        #expect(trend?.summary.contains("60 minutes more") == true)
        let same = SleepAnalysis.nights(
            from: previous +
                routine(calendar, from: DateComponents(year: 2026, month: 6, day: 14), nights: 7, bed: (23, 0), wake: (6, 0), hours: 7.1),
            calendar: calendar
        )
        #expect(SleepAnalysis.weeklyTrend(nights: same, asOf: now, calendar: calendar)?.direction == .aboutTheSame)
    }

    @Test("No previous week means no comparison; a thin current week means no trend at all")
    func thin() throws {
        let calendar = utc()
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 20, hour: 12)))
        let onlyCurrent = SleepAnalysis.nights(
            from: routine(calendar, from: DateComponents(year: 2026, month: 6, day: 14), nights: 6, bed: (23, 0), wake: (6, 0), hours: 7),
            calendar: calendar
        )
        let trend = SleepAnalysis.weeklyTrend(nights: onlyCurrent, asOf: now, calendar: calendar)
        #expect(trend != nil && trend?.difference == nil && trend?.direction == nil)
        #expect(SleepAnalysis.weeklyTrend(nights: Array(onlyCurrent.prefix(2)), asOf: now, calendar: calendar) == nil)
    }

    @Test("The same nights read the same in two time zones: both are read on their own clock")
    func timeZones() throws {
        for zone in ["UTC", "Asia/Tokyo", "America/Los_Angeles"] {
            let calendar = utc(zone)
            let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 20, hour: 12)))
            let events = routine(
                calendar,
                from: DateComponents(year: 2026, month: 6, day: 6),
                nights: 14,
                bed: (23, 0),
                wake: (7, 0),
                hours: 8
            )
            let nights = SleepAnalysis.nights(from: events, calendar: calendar)
            #expect(SleepAnalysis.consistency(nights: nights, asOf: now, calendar: calendar)?.level == .steady, "\(zone)")
        }
    }

    @Test("Sleep is personal-only, and nothing about it is ordered or medical")
    func personalOnly() throws {
        #expect(TrackingRegistry.sharing(of: .healthSleep) == .personalOnly)
        #expect(!TrackingRegistry.isCompetitiveEligible(.healthSleep))
        let calendar = utc()
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 20, hour: 12)))
        let nights = SleepAnalysis.nights(
            from: routine(calendar, from: DateComponents(year: 2026, month: 6, day: 6), nights: 14, bed: (23, 0), wake: (7, 0), hours: 8),
            calendar: calendar
        )
        let words = [
            SleepAnalysis.consistency(nights: nights, asOf: now, calendar: calendar)?.summary,
            SleepAnalysis.weeklyTrend(nights: nights, asOf: now, calendar: calendar)?.summary
        ]
        .compactMap { $0 }.joined(separator: " ").lowercased()
        for banned in ["insomnia", "disorder", "diagnos", "healthy", "unhealthy", "should", "doctor", "score"] {
            #expect(!words.contains(banned), "\(banned)")
        }
    }
}

// MARK: Personal insights

@Suite("Personal insights")
struct PersonalInsightTests {
    private let calendar = utc()
    private let now = utc().date(from: DateComponents(year: 2026, month: 6, day: 30, hour: 12))!

    private func readings(_ source: TrackingSourceID, _ values: [Int: Double]) -> [TrackingEvent] {
        values.map { back, value in
            let start = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -back, to: now)!)
            return TrackingEvent(
                sourceID: source, dedupKey: "day-\(back)", measurement: value, unit: .beatsPerMinute, timestamp: start,
                periodStart: start, periodEnd: start.addingTimeInterval(86_400), evidence: .deviceCorroborated
            )
        }
    }

    @Test("They are opt-in, personal-only and never rankable; respiratory rate is deliberately not offered")
    func registry() {
        #expect(TrackingRegistry.personalInsightSources.count == 3)
        for source in TrackingRegistry.personalInsightSources {
            #expect(TrackingRegistry.isOptIn(source))
            #expect(!TrackingRegistry.isEnabledByDefault(source))
            #expect(TrackingRegistry.sharing(of: source) == .personalOnly)
            #expect(TrackingRegistry.onboardingHealthRequest(commitmentSources: [source], includeSleep: true) == [.healthSleep])
            #expect(TrackingSource.source(source) != nil)
            for use in [ShareUse.sharedTotal, .individualRanking] {
                #expect(!SharingPolicy.mayContribute(source: source, consent: true, to: use))
            }
        }
        #expect(!TrackingSource.all.contains { $0.id.rawValue.contains("respiratory") })
        #expect(TrackingRegistry.isEnabledByDefault(.healthSteps))
    }

    @Test("A week above the person's own usual reads as higher, and nothing is claimed beyond that")
    func trend() {
        var values: [Int: Double] = [:]
        for back in 0 ... 6 {
            values[back] = 66
        }
        for back in 7 ... 36 {
            values[back] = 60
        }
        let result = PersonalInsights.trend(
            for: .insightRestingHeartRate,
            events: readings(.insightRestingHeartRate, values),
            asOf: now,
            calendar: calendar
        )
        #expect(result?.direction == .higher)
        #expect(result?.recentDays == 7 && result?.baselineDays == 30)
        #expect(abs((result?.changeFraction ?? 0) - 0.1) < 0.001)
        let about = PersonalInsights.trend(
            for: .insightRestingHeartRate, events: readings(.insightRestingHeartRate, values.mapValues { _ in 60 }), asOf: now,
            calendar: calendar
        )
        #expect(about?.direction == .aboutTheSame)
    }

    @Test("Too little data means no insight, and missing days are skipped, not counted as zero")
    func thin() {
        #expect(PersonalInsights.trend(for: .insightRestingHeartRate, events: [], asOf: now, calendar: calendar) == nil)
        let recentOnly = readings(.insightRestingHeartRate, [0: 60, 1: 60, 2: 60, 3: 60])
        #expect(PersonalInsights.trend(for: .insightRestingHeartRate, events: recentOnly, asOf: now, calendar: calendar) == nil)
        // Gaps in the baseline do not drag the usual toward zero.
        var sparse: [Int: Double] = [0: 60, 1: 60, 2: 60]
        for back in stride(from: 8, through: 36, by: 3) {
            sparse[back] = 60
        }
        let result = PersonalInsights.trend(
            for: .insightRestingHeartRate,
            events: readings(.insightRestingHeartRate, sparse),
            asOf: now,
            calendar: calendar
        )
        #expect(result?.baselineAverage == 60)
    }

    @Test("Only the three insight sources can be trended, and the wording carries no diagnosis words")
    func wording() {
        #expect(PersonalInsights.trend(for: .healthSteps, events: [], asOf: now, calendar: calendar) == nil)
        var text = ""
        for source in TrackingRegistry.personalInsightSources {
            text += PersonalInsights.explanation(for: source) + TrackingRegistry
                .permissionReason(for: source) + (TrackingSource.source(source)?.detail ?? "")
        }
        for direction in [PersonalInsightTrend.Direction.higher, .lower, .aboutTheSame] {
            text += PersonalInsightTrend(
                source: .insightHeartRateVariability, recentAverage: 1, baselineAverage: 1, recentDays: 7, baselineDays: 30,
                direction: direction
            ).summary
        }
        for banned in [
            "diagnos",
            "disease",
            "condition",
            "risk",
            "abnormal",
            "warning",
            "doctor",
            "treat",
            "cardiac",
            "illness",
            "healthy"
        ] {
            #expect(!text.lowercased().contains(banned), "\(banned)")
        }
    }
}

// MARK: Per-source switches and store

@Suite("Per-source controls")
struct SourceSwitchTests {
    @Test("A source follows its default until the person chooses: everything on, insights off")
    func defaults() async {
        let store = InMemoryTrackingStore()
        #expect(await store.isSourceEnabled(.healthSteps))
        #expect(await !store.isSourceEnabled(.insightRestingHeartRate))
        await store.setSource(.healthSteps, enabled: false)
        await store.setSource(.insightRestingHeartRate, enabled: true)
        #expect(await !store.isSourceEnabled(.healthSteps))
        #expect(await store.isSourceEnabled(.insightRestingHeartRate))
        #expect(await store.lastSuccessfulSync(for: .healthSteps) == nil)
        let date = DevelopmentFixtures.referenceDate
        await store.recordSuccessfulSync(date, for: .healthSteps)
        #expect(await store.lastSuccessfulSync(for: .healthSteps) == date)
    }

    @Test("Store data written before switches existed still reads, with defaults")
    func migration() throws {
        let old = Data(#"{"schemaVersion":1,"events":[],"anchors":{},"usesSampleData":true}"#.utf8)
        let data = try JSONDecoder().decode(TrackingStoreData.self, from: old)
        #expect(data.usesSampleData)
        #expect(data.sourceSwitches.isEmpty && data.lastSuccessfulSync.isEmpty)
        #expect(data.isSourceEnabled(.healthSleep) && !data.isSourceEnabled(.insightCardioFitness))
        var changed = data
        changed.sourceSwitches[TrackingSourceID.healthSleep.rawValue] = false
        changed.lastSuccessfulSync["healthkit.sleep"] = DevelopmentFixtures.referenceDate
        let round = try JSONDecoder().decode(TrackingStoreData.self, from: JSONEncoder().encode(changed))
        #expect(round == changed && !round.isSourceEnabled(.healthSleep))
    }
}

// MARK: Sharing enforcement

@Suite("Sharing classes")
struct SharingPolicyTests {
    private let calendar = utc()
    private let monday = utc().date(from: DateComponents(year: 2026, month: 6, day: 1))!
    private let admin = UserID()
    private let ana = UserID(UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000001")!)
    private let ben = UserID(UUID(uuidString: "BBBBBBBB-0000-4000-8000-000000000002")!)

    private func day(_ offset: Int) -> Date {
        monday.addingTimeInterval(Double(offset) * 86_400 + 10 * 3600)
    }

    private func goal(_ owner: UserID, source: TrackingSourceID?, consent: Bool, limit: Bool = false) -> Goal {
        Goal(
            ownerID: owner, title: "Goal", category: .fitness,
            target: GoalTarget(metric: .duration, value: 1800, cadence: .daily, bound: limit ? .atMost : .atLeast),
            tracking: source == nil ? .manual : .automaticWhenAuthorized, trackingSource: source,
            createdAt: monday.addingTimeInterval(-10 * 86_400), sharesProgress: consent
        )
    }

    private func challenge(_ kind: ChallengeKind) -> Challenge {
        Challenge(
            circleID: CircleID(), creatorID: admin, title: "Test", startDate: monday, endDate: day(14), kind: kind, measure: .duration,
            target: 4 * 3600, leaderboardEnabled: true, restDaysPerWeek: 1,
            createdAt: monday.addingTimeInterval(-86_400)
        )
    }

    private func input(_ challenge: Challenge, _ goal: Goal) -> ChallengeEngine.Input {
        ChallengeEngine.Input(
            participant: ChallengeParticipant(
                challengeID: challenge.id, userID: goal.ownerID, joinedAt: monday, commitments: [ChallengeCommitment(goal: goal)]
            ),
            entries: [ProgressEntry(goalID: goal.id, value: 3600, recordedAt: day(1))]
        )
    }

    private var engine: ChallengeEngine {
        ChallengeEngine(calendar: calendar)
    }

    private let allUses: [ShareUse] = [.sharedTotal, .individualRanking, .completionTick]

    @Test("The policy table: every source class against every use, with and without consent")
    func table() {
        let personal = TrackingSourceID.healthSleep
        let collective = TrackingSourceID.healthMindfulMinutes
        let competitive = TrackingSourceID.healthSteps
        for use in allUses {
            // Hand-entered: joining is the consent.
            #expect(SharingPolicy.mayContribute(source: nil, consent: false, to: use))
            // Without consent, no automatic source takes part in anything.
            for source in [personal, collective, competitive] {
                #expect(!SharingPolicy.mayContribute(source: source, consent: false, to: use))
            }
        }
        #expect(!SharingPolicy.mayContribute(source: personal, consent: true, to: .sharedTotal))
        #expect(!SharingPolicy.mayContribute(source: personal, consent: true, to: .individualRanking))
        #expect(
            SharingPolicy.mayContribute(source: personal, consent: true, to: .completionTick),
            "a done / not-done tick is the most a private reading can share"
        )
        #expect(SharingPolicy.mayContribute(source: collective, consent: true, to: .sharedTotal))
        #expect(SharingPolicy.mayContribute(source: collective, consent: true, to: .completionTick))
        #expect(!SharingPolicy.mayContribute(source: collective, consent: true, to: .individualRanking))
        for use in allUses {
            #expect(SharingPolicy.mayContribute(source: competitive, consent: true, to: use))
        }
    }

    @Test("Every registered source obeys its class")
    func everySource() {
        for source in TrackingSource.all.map(\.id) {
            switch TrackingRegistry.sharing(of: source) {
            case .personalOnly:
                #expect(!SharingPolicy.mayContribute(source: source, consent: true, to: .sharedTotal), "\(source)")
                #expect(!SharingPolicy.mayContribute(source: source, consent: true, to: .individualRanking), "\(source)")
            case .collectiveOnly:
                #expect(!SharingPolicy.mayContribute(source: source, consent: true, to: .individualRanking), "\(source)")
                #expect(SharingPolicy.mayContribute(source: source, consent: true, to: .sharedTotal), "\(source)")
            case .competitiveEligible:
                #expect(SharingPolicy.mayContribute(source: source, consent: true, to: .individualRanking), "\(source)")
            }
        }
    }

    @Test("Consent is off by default and a goal saved before it existed reads as off")
    func consentDefault() throws {
        #expect(!goal(ana, source: .healthSteps, consent: false).sharesProgress)
        let sample = goal(ana, source: .healthSteps, consent: true)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(sample)) as? [String: Any])
        json.removeValue(forKey: "sharesProgress")
        let old = try JSONDecoder().decode(Goal.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(!old.sharesProgress)
        #expect(old.target.bound == .atLeast)
    }

    @Test("A together challenge adds a mindful-minutes goal with consent but never a sleep goal, and a ranking uses neither")
    func challengeTotals() {
        let together = challenge(.collective)
        let mindful = goal(ana, source: .healthMindfulMinutes, consent: true)
        let sleep = goal(ben, source: .healthSleep, consent: true)
        let totals = engine.progress(for: together, inputs: [input(together, mindful), input(together, sleep)], circle: nil, now: day(5))
        #expect(totals.total == 3600, "only the collective-class reading counts toward the shared total")
        let race = challenge(.competitive)
        let ranked = engine.progress(for: race, inputs: [input(race, mindful), input(race, sleep)], circle: nil, now: day(5))
        #expect(ranked.standings.allSatisfy { $0.rank == nil && $0.contribution == 0 })
    }

    @Test("Without consent an automatic goal contributes to nothing, even a competitive-class one")
    func consentRequired() throws {
        let race = challenge(.competitive)
        let steps = goal(ana, source: .healthSteps, consent: false)
        let consented = goal(ben, source: .healthSteps, consent: true)
        let manual = try goal(UserID(#require(UUID(uuidString: "CCCCCCCC-0000-4000-8000-000000000003"))), source: nil, consent: false)
        let result = engine.progress(
            for: race,
            inputs: [input(race, steps), input(race, consented), input(race, manual)],
            circle: nil,
            now: day(5)
        )
        #expect(result.standing(of: ana)?.contribution == 0)
        #expect(result.standing(of: ben)?.rank != nil)
        #expect(result.standing(of: manual.ownerID)?.rank != nil)
    }

    @Test("A commitment frozen before consent existed decodes as hand-entered and keeps counting")
    func frozenCommitments() throws {
        let frozen = ChallengeCommitment(goal: goal(ana, source: .healthSteps, consent: true))
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(frozen)) as? [String: Any])
        json.removeValue(forKey: "trackingSource")
        json.removeValue(forKey: "sharesProgress")
        json.removeValue(forKey: "isLimit")
        let old = try JSONDecoder().decode(ChallengeCommitment.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.trackingSource == nil && !old.sharesProgress && !old.isLimit)
        #expect(SharingPolicy.mayContribute(old, to: .individualRanking))
    }

    @Test("Circle boards and the leaderboard leave out anything the policy keeps out")
    func boards() {
        let week = DateInterval(start: monday, end: day(7))
        let manual = goal(ana, source: nil, consent: false)
        let steps = goal(ben, source: .healthSteps, consent: true)
        let sleep = goal(admin, source: .healthSleep, consent: true)
        let rows = engine.circleRanking(
            members: [
                (ana, [manual], [ProgressEntry(goalID: manual.id, value: 1800, recordedAt: day(0))]),
                (ben, [steps], [ProgressEntry(goalID: steps.id, value: 1800, recordedAt: day(0))]),
                (admin, [sleep], [ProgressEntry(goalID: sleep.id, value: 1800, recordedAt: day(0))]),
            ],
            period: week, now: day(8)
        )
        #expect(Set(rows.map(\.userID)) == [ana, ben])
        let snapshot = ProgressionEngine(calendar: calendar).snapshot(for: manual, entries: [], asOf: day(1))
        let board = LeaderboardEngine.rank([
            LeaderboardEngine.Input(userID: ana, ranked: [(manual, snapshot)]),
            LeaderboardEngine.Input(userID: admin, ranked: [(sleep, snapshot)]),
        ])
        #expect(board.map(\.userID) == [ana], "a private reading never reaches the board, even with consent")
    }

    @Test("A shared goal cannot count an unshared automatic commitment, or a limit")
    func sharedGoals() {
        #expect(CollectivePolicy.ineligibility(of: goal(ana, source: .focusTimer, consent: false), for: ana) == .notShared)
        #expect(CollectivePolicy.ineligibility(of: goal(ana, source: .focusTimer, consent: true), for: ana) == nil)
        #expect(CollectivePolicy.ineligibility(of: goal(ana, source: nil, consent: false), for: ana) == nil)
        #expect(CollectivePolicy.ineligibility(of: goal(ana, source: nil, consent: false, limit: true), for: ana) == .limit)
        #expect(
            CollectivePolicy.ineligibility(of: goal(ana, source: .healthSteps, consent: true), for: ana) == .appleHealth,
            "Health-fed goals stay out of shared goals"
        )
    }

    @Test("Explanations are given for what is held back, and none when it is allowed")
    func explanations() {
        #expect(SharingPolicy.explanation(for: goal(ana, source: .healthSteps, consent: false), use: .individualRanking) != nil)
        #expect(SharingPolicy.explanation(for: goal(ana, source: .healthSleep, consent: true), use: .sharedTotal)?
            .contains("private") == true)
        #expect(SharingPolicy.explanation(for: goal(ana, source: .healthSteps, consent: true), use: .individualRanking) == nil)
    }
}

// MARK: Targets: bounds and units

@Suite("Minimum and maximum targets and units")
struct TargetBoundTests {
    private let calendar = utc()
    private let owner = UserID()
    private let start = utc().date(from: DateComponents(year: 2026, month: 6, day: 1))!
    private func at(_ day: Int, hour: Int = 12) -> Date {
        start.addingTimeInterval(Double(day) * 86_400 + Double(hour) * 3600)
    }

    private func limitGoal(cadence: GoalCadence = .daily) -> Goal {
        Goal(
            ownerID: owner, title: "Screen time", category: .wellness,
            target: GoalTarget(metric: .duration, value: 2 * 3600, cadence: cadence, bound: .atMost), createdAt: start
        )
    }

    @Test("Targets saved before bounds existed decode as a minimum, and a yes/no target is never a limit")
    func codable() throws {
        let old = Data(#"{"metric":{"duration":{}},"value":1800,"cadence":{"daily":{}}}"#.utf8)
        let target = try JSONDecoder().decode(GoalTarget.self, from: old)
        #expect(target.bound == .atLeast && target.value == 1800)
        let limit = GoalTarget(metric: .duration, value: 7200, cadence: .daily, bound: .atMost)
        #expect(try JSONDecoder().decode(GoalTarget.self, from: JSONEncoder().encode(limit)) == limit)
        #expect(GoalTarget(metric: .completion, value: 1, cadence: .daily, bound: .atMost).bound == .atLeast)
        let unknown = Data(#"{"metric":{"duration":{}},"value":60,"cadence":{"daily":{}},"bound":"exactly"}"#.utf8)
        #expect(try JSONDecoder().decode(GoalTarget.self, from: unknown).bound == .atLeast)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(
            GoalTarget.self,
            from: Data(#"{"metric":{"duration":{}},"value":0,"cadence":{"daily":{}}}"#.utf8)
        ) }
    }

    @Test("A ceiling is judged when its day is over: within it is kept, over it is just over, nothing logged is no data")
    func dailyLimit() {
        let goal = limitGoal()
        let entries = [
            ProgressEntry(goalID: goal.id, value: 3600, recordedAt: at(1)), // 1h: within
            ProgressEntry(goalID: goal.id, value: 3 * 3600, recordedAt: at(2)), // 3h: over
            ProgressEntry(goalID: goal.id, value: 600, recordedAt: at(4)), // today
        ]
        let calendarModel = CommitmentCalendar(calendar: calendar)
        let days = calendarModel.days(
            for: goal,
            entries: entries,
            in: DateInterval(start: at(1, hour: 0), end: at(5, hour: 0)),
            asOf: at(4, hour: 18)
        )
        #expect(days.map(\.state) == [.completed, .partial, .quiet, .partial])
        let status = calendarModel.status(for: goal, entries: entries, asOf: at(4, hour: 18))
        #expect(status.isLimit && status.state == .partial && !status.isComplete && status.completedAt == nil)
        #expect(!status.isOverLimit)
        let over = calendarModel.status(
            for: goal, entries: [ProgressEntry(goalID: goal.id, value: 3 * 3600, recordedAt: at(4))], asOf: at(4, hour: 18)
        )
        #expect(over.isOverLimit && over.state != .complete, "reaching a ceiling is never completion")
        let completions = calendarModel.completions(for: goal, entries: entries, asOf: at(4, hour: 18))
        #expect(completions.count == 1, "only the finished, within-limit day is a kept day")
    }

    @Test("Limits earn no streak, achievement, costume day, reminder or log completion, and a ring never shows complete")
    func containment() {
        let goal = limitGoal()
        let entries = [ProgressEntry(goalID: goal.id, value: 7200, recordedAt: at(1))]
        let snapshot = ProgressionEngine(calendar: calendar).snapshot(for: goal, entries: entries, asOf: at(1, hour: 18))
        #expect(!snapshot.isComplete && snapshot.currentStreak == nil)
        #expect(ConsistencyEngine.qualifyingDays(for: goal, entries: entries, calendar: calendar, now: at(3)).isEmpty)
        #expect(AchievementStats.progressStats(goals: [goal], entries: entries, calendar: calendar, now: at(3)).commitmentsCompleted == 0)
        #expect(!SharingPolicy.mayContribute(goal, to: .sharedTotal))
        #expect(!SharingPolicy.mayContribute(ChallengeCommitment(goal: goal), to: .individualRanking))
    }

    @Test("Target.isMet is a floor by default, and a ceiling only after the period, with data")
    func isMet() {
        let floor = GoalTarget(metric: .duration, value: 8 * 3600, cadence: .daily)
        #expect(floor.isMet(by: 8 * 3600, periodIsOver: false))
        #expect(!floor.isMet(by: 7 * 3600, periodIsOver: true))
        let ceiling = GoalTarget(metric: .duration, value: 2 * 3600, cadence: .daily, bound: .atMost)
        #expect(!ceiling.isMet(by: 3600, periodIsOver: false))
        #expect(ceiling.isMet(by: 3600, periodIsOver: true))
        #expect(!ceiling.isMet(by: 3 * 3600, periodIsOver: true) && ceiling.isOverLimit(3 * 3600))
        #expect(!ceiling.isMet(by: 0, periodIsOver: true, hasData: false))
    }

    @Test("Distance and time convert exactly between units, and only within a kind")
    func units() {
        #expect(TargetUnit.miles.convert(1, to: .kilometers).map { abs($0 - 1.609344) < 1e-9 } == true)
        #expect(TargetUnit.kilometers.convert(5, to: .miles).map { abs($0 - 3.1068559611867) < 1e-9 } == true)
        #expect(TargetUnit.hours.convert(1.5, to: .minutes) == 90)
        #expect(TargetUnit.minutes.convert(90, to: .hours) == 1.5)
        #expect(TargetUnit.miles.convert(1, to: .minutes) == nil)
        #expect(TargetUnit.distanceUnit(forLabel: "Miles") == .miles && TargetUnit.distanceUnit(forLabel: "km") == .kilometers)
        #expect(TargetUnit.distanceUnit(forLabel: "pages") == nil)
        let run = GoalTarget(metric: .quantity(unitLabel: "km"), value: 10, cadence: .weekly)
        let miles = run.converted(to: .miles)
        #expect(miles?.metric == .quantity(unitLabel: "mi") && abs((miles?.value ?? 0) - 6.2137119) < 1e-6)
        #expect(GoalTarget(metric: .quantity(unitLabel: "pages"), value: 10, cadence: .weekly).converted(to: .miles) == nil)
        let sleep = GoalTarget(metric: .duration, value: 8 * 3600, cadence: .daily, bound: .atLeast)
        #expect(sleep.value(in: .hours) == 8 && sleep.value(in: .minutes) == 480)
        #expect(run.converted(to: .miles)?.bound == .atLeast)
        #expect(TargetUnit.display(6.2137119) == "6.21" && TargetUnit.display(8) == "8")
    }

    @Test("Step goals from before consent existed keep working: a hand-entered goal and its history are unchanged")
    func existingGoalsKeepWorking() {
        let existing = Goal(
            ownerID: owner,
            title: "Read",
            category: .reading,
            target: GoalTarget(metric: .count(unitLabel: "pages"), value: 20, cadence: .daily),
            createdAt: start
        )
        #expect(existing.target.bound == .atLeast && !existing.sharesProgress)
        #expect(SharingPolicy.mayContribute(existing, to: .individualRanking))
    }
}

// MARK: Onboarding and privacy regressions

@Suite("Registry regressions")
struct RegistryRegressionTests {
    @Test("Onboarding's Health request is the chosen commitments' readings, plus sleep only when opted in, and never more")
    func onboardingRequestRule() {
        // Nothing chosen: no request at all.
        #expect(TrackingRegistry.onboardingHealthRequest(commitmentSources: [], includeSleep: false).isEmpty)
        // The commitments' readings, once each, in order.
        #expect(TrackingRegistry.onboardingHealthRequest(
            commitmentSources: [.healthWorkouts, .healthWorkoutMinutes, .healthWorkouts], includeSleep: false
        ) == [.healthWorkouts, .healthWorkoutMinutes])
        // Sleep only when turned on, and only once even if a commitment is also a sleep one.
        #expect(TrackingRegistry.onboardingHealthRequest(commitmentSources: [.healthSteps], includeSleep: true)
            == [.healthSteps, .healthSleep])
        #expect(TrackingRegistry.onboardingHealthRequest(commitmentSources: [.healthSleep], includeSleep: true) == [.healthSleep])
        #expect(TrackingRegistry.onboardingOptionalHealthSource == .healthSleep)
        // Sources that are not Health readings, and the optional personal insights, never ride along.
        let notAsked: [TrackingSourceID] = [.focusTimer] + TrackingRegistry.personalInsightSources
        #expect(TrackingRegistry.onboardingHealthRequest(commitmentSources: notAsked, includeSleep: false).isEmpty)
    }

    @Test("Nothing in the Supabase layer carries tracking events or raw samples")
    func noRawUploads() throws {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/InItSupabase")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        let forbidden = [
            "TrackingEvent",
            "TrackingStore",
            "TrackingBatch",
            "TrackingProvider",
            "HealthKit",
            "HKSample",
            "HKQuantity",
            "SleepNight",
            "ActivityRingDay",
            "PersonalInsightTrend",
            "NutritionHealthReading",
            // Automatic group contributions (ADR 0021): only the derived day travels, through the existing contribute call.
            "GroupContributionPlanner",
            "GroupContributionOutbox",
            "GroupCommitmentTrackingLink",
            "ContributionZoneEra",
            "PlannedContributionDay"
        ]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in forbidden {
                #expect(!text.contains(word), "\(file.lastPathComponent) mentions \(word)")
            }
        }
    }

    @Test("Type-level guard: tracking events are not part of any shared-progress type")
    func sharedTypesCarryNoReadings() throws {
        // A shared total is built from progress entries, never events: encoding a commitment, a
        // participant or a challenge book can't contain a reading.
        let event = TrackingEvent(
            sourceID: .healthSleep, dedupKey: "secret-night", measurement: 27_000, unit: .seconds, timestamp: Date(), periodStart: Date(),
            periodEnd: Date(), evidence: .deviceCorroborated
        )
        let goal = Goal(
            ownerID: UserID(), title: "Sleep", category: .sleep, target: GoalTarget(metric: .duration, value: 8 * 3600, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSleep, sharesProgress: true
        )
        let participant = ChallengeParticipant(
            challengeID: ChallengeID(), userID: goal.ownerID, joinedAt: Date(), commitments: [ChallengeCommitment(goal: goal)]
        )
        let text = try String(decoding: JSONEncoder().encode(participant), as: UTF8.self)
        #expect(!text.contains(event.dedupKey) && !text.contains("27000"))
    }
}
