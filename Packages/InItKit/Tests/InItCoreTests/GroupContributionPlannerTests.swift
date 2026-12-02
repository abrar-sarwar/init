import Foundation
import Testing
@testable import InItCore

enum ContributionTestKit {
    static let user = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!)
    /// Thursday 3 December 2026, 09:00 UTC.
    static let now = Date(timeIntervalSince1970: 1_796_288_400)

    static func day(_ y: Int, _ m: Int, _ d: Int) -> LocalDay {
        LocalDay(year: y, month: m, day: d)
    }

    static func instant(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, zone: String = "UTC") -> Date {
        MemberCalendar.startOfDay(day(y, m, d), timeZoneID: zone).addingTimeInterval(Double(h) * 3600 + Double(min) * 60)
    }

    static func commitment(
        mode: CommitmentMode = .together, source: TrackingSourceID? = .healthSteps, unit: String = "steps",
        category: GoalCategory = .fitness, tags: Set<SensitiveMetricTag> = [], daily: Double = 8000,
        start: LocalDay = day(2026, 11, 30), end: LocalDay = day(2026, 12, 13), completedAt: Date? = nil
    ) throws -> GroupCommitment {
        try GroupCommitment(
            circleID: nil, creatorID: user, title: "Move together", mode: mode,
            metric: CommitmentMetric(source: source, category: category, tags: tags, unitLabel: unit),
            sharedTarget: mode == .together ? 100_000 : 0, targetPeriod: .overall, dailyTarget: daily, restDaysPerWeek: 1,
            startDay: start, endDay: end, completedAt: completedAt, createdAt: now, screensKeywords: false
        )
    }

    static func participation(
        _ commitment: GroupCommitment, state: ParticipationState = .joined, zone: String = "UTC", sharing: SharingDetail = .amount,
        consent: Bool = false, joined: Date = instant(2026, 11, 30, 0), restDays: Set<LocalDay> = [], pauses: [DaySpan] = [],
        exit: LocalDay? = nil, target: Double? = nil, user: UserID = user
    ) -> CommitmentParticipation {
        CommitmentParticipation(
            commitmentID: commitment.id, userID: user, state: state,
            settings: ParticipationSettings(timeZoneID: zone, sharing: sharing, competitiveConsent: consent, individualDailyTarget: target),
            joinedAt: joined, restDays: restDays, pauses: pauses, exitDay: exit
        )
    }

    /// A whole-day reading, keyed like the Health provider keys them.
    static func dayEvent(
        _ key: String, _ amount: Double, source: TrackingSourceID = .healthSteps, unit: TrackingUnit = .steps,
        prefix: String = "day", sample: Bool = false
    ) -> TrackingEvent {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        let noon = instant(parts[0], parts[1], parts[2], 12)
        return TrackingEvent(
            sourceID: source, dedupKey: "\(prefix)-\(key)", measurement: amount, unit: unit, timestamp: noon,
            periodStart: noon.addingTimeInterval(-43_200), periodEnd: noon.addingTimeInterval(43_200),
            evidence: .deviceCorroborated, isSample: sample
        )
    }

    static func workout(_ id: String, at date: Date, amount: Double = 1, unit: TrackingUnit = .count) -> TrackingEvent {
        TrackingEvent(
            sourceID: .healthWorkouts, dedupKey: id, measurement: amount, unit: unit, timestamp: date,
            periodStart: date.addingTimeInterval(-1800), periodEnd: date, evidence: .deviceCorroborated
        )
    }

    static func input(
        _ commitment: GroupCommitment, _ participation: CommitmentParticipation? = nil, source: TrackingSourceID? = .healthSteps,
        events: [TrackingEvent], eras: [ContributionZoneEra] = [], now: Date = ContributionTestKit.now, consent: Bool = true,
        isLimit: Bool = false
    ) -> GroupContributionPlanner.Input {
        .init(
            commitment: commitment, userID: user, participation: participation ?? self.participation(commitment), source: source,
            events: events, zoneEras: eras, now: now, allowsAutomaticSharing: consent, isLimit: isLimit
        )
    }
}

@Suite("Group contribution planner")
struct GroupContributionPlannerTests {
    typealias K = ContributionTestKit

    @Test("One derived day per local day with data, in the commitment's unit")
    func stepsPerDay() throws {
        let c = try K.commitment()
        let plan = GroupContributionPlanner.plan(K.input(c, events: [
            K.dayEvent("2026-11-30", 9000), K.dayEvent("2026-12-01", 4200), K.dayEvent("2026-12-03", 2500),
        ]))
        #expect(plan.skipped == nil)
        #expect(plan.days == [
            PlannedContributionDay(day: K.day(2026, 11, 30), value: 9000, completed: true),
            PlannedContributionDay(day: K.day(2026, 12, 1), value: 4200, completed: false),
            PlannedContributionDay(day: K.day(2026, 12, 3), value: 2500, completed: false),
        ])
    }

    @Test("Days without data send nothing, and a zero reading is not data")
    func missingIsNotZero() throws {
        let c = try K.commitment()
        let plan = GroupContributionPlanner.plan(K.input(c, events: [K.dayEvent("2026-12-01", 0), K.dayEvent("2026-12-02", 100)]))
        #expect(plan.days.map(\.day) == [K.day(2026, 12, 2)])
        #expect(GroupContributionPlanner.plan(K.input(c, events: [])).days.isEmpty)
    }

    @Test("Nothing before the member joined, after they left, outside the window or in their future")
    func windowBounds() throws {
        let c = try K.commitment(start: K.day(2026, 12, 1), end: K.day(2026, 12, 10))
        let events = ["2026-11-29", "2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-12"].map { K.dayEvent($0, 1000) }
        let joinedLate = K.participation(c, joined: K.instant(2026, 12, 2, 20))
        #expect(GroupContributionPlanner.plan(K.input(c, joinedLate, events: events)).days.map(\.day)
            == [K.day(2026, 12, 2), K.day(2026, 12, 3)])
        let left = K.participation(c, exit: K.day(2026, 12, 2))
        #expect(GroupContributionPlanner.plan(K.input(c, left, events: events)).days.map(\.day) == [K.day(2026, 12, 1), K.day(2026, 12, 2)])
    }

    @Test("Not joined, no consent, a limit, a manual link or a closed commitment: nothing")
    func gates() throws {
        let c = try K.commitment()
        let events = [K.dayEvent("2026-12-01", 9000)]
        for state in [ParticipationState.invited, .paused, .left, .removed] {
            let plan = GroupContributionPlanner.plan(K.input(c, K.participation(c, state: state), events: events))
            #expect(plan.days.isEmpty && plan.skipped == .notTakingPart)
        }
        #expect(GroupContributionPlanner.plan(K.input(c, events: events, consent: false)).skipped == .noConsent)
        #expect(GroupContributionPlanner.plan(K.input(c, events: events, isLimit: true)).skipped == .limitMetric)
        #expect(GroupContributionPlanner.plan(K.input(c, source: nil, events: events)).skipped == .manualLink)
        let later = K.instant(2026, 12, 20)
        #expect(GroupContributionPlanner.plan(K.input(c, events: events, now: later)).skipped == .outsideWindow)
        let done = try K.commitment(completedAt: K.now)
        #expect(GroupContributionPlanner.plan(K.input(done, events: events)).skipped == .outsideWindow)
        var deleted = K.participation(c)
        deleted.accountDeleted = true
        #expect(GroupContributionPlanner.plan(K.input(c, deleted, events: events)).skipped == .notTakingPart)
    }

    @Test("Paused days send nothing; rest days still carry real data")
    func pausesAndRestDays() throws {
        let c = try K.commitment()
        let p = K.participation(
            c, restDays: [K.day(2026, 12, 1)], pauses: [DaySpan(from: K.day(2026, 12, 2), through: K.day(2026, 12, 2))]
        )
        let plan = GroupContributionPlanner.plan(K.input(
            c,
            p,
            events: ["2026-12-01", "2026-12-02", "2026-12-03"].map { K.dayEvent($0, 500) }
        ))
        #expect(plan.days.map(\.day) == [K.day(2026, 12, 1), K.day(2026, 12, 3)])
    }

    @Test("Kilometres, miles, minutes and hours convert; other units are dropped, not coerced")
    func unitConversion() throws {
        func plan(unit: String, source: TrackingSourceID, _ event: TrackingEvent, daily: Double = 1) throws -> GroupContributionPlan {
            let c = try K.commitment(source: source, unit: unit, daily: daily)
            return GroupContributionPlanner.plan(K.input(c, source: source, events: [event]))
        }
        let ten = K.dayEvent("2026-12-01", 10_000, source: .healthDistance, unit: .meters)
        #expect(try plan(unit: "km", source: .healthDistance, ten).days.first?.value == 10)
        let miles = try #require(plan(unit: "miles", source: .healthDistance, ten).days.first?.value)
        #expect(abs(miles - 6.214) < 0.001)
        let minutes = K.dayEvent("2026-12-01", 5400, source: .healthWorkoutMinutes, unit: .seconds)
        #expect(try plan(unit: "minutes", source: .healthWorkoutMinutes, minutes, daily: 30).days.first?.value == 90)
        #expect(try plan(unit: "hours", source: .healthWorkoutMinutes, minutes).days.first?.value == 1.5)
        // A steps reading can't answer a distance commitment, and a distance can't answer a "sessions" one.
        #expect(try plan(unit: "km", source: .healthDistance, K.dayEvent("2026-12-01", 5000, source: .healthDistance, unit: .steps)).days
            .isEmpty)
        #expect(try plan(unit: "sessions", source: .healthWorkoutMinutes, minutes).days.isEmpty)
        // Incompatible units never turn a day into a zero or a guess.
        #expect(try plan(unit: "km", source: .healthDistance, ten).days.count == 1)
    }

    @Test("Several workouts in a day add up; the same workout twice counts once")
    func duplicatesAndWorkouts() throws {
        let c = try K.commitment(source: .healthWorkouts, unit: "workouts", category: .fitness, daily: 1)
        let a = K.workout("w-a", at: K.instant(2026, 12, 1, 7))
        let b = K.workout("w-b", at: K.instant(2026, 12, 1, 18))
        let plan = GroupContributionPlanner.plan(K.input(c, source: .healthWorkouts, events: [a, b, a, b]))
        #expect(plan.days == [PlannedContributionDay(day: K.day(2026, 12, 1), value: 2, completed: true)])
        // A whole-day reading keyed twice (a revised copy) is one day, taking the larger.
        let steps = try GroupContributionPlanner.plan(K.input(
            K.commitment(),
            events: [K.dayEvent("2026-12-01", 5000), K.dayEvent("2026-12-01", 5600)]
        ))
        #expect(steps.days.first?.value == 5600)
    }

    @Test("Sample data is never sent")
    func sampleExcluded() throws {
        let c = try K.commitment()
        #expect(GroupContributionPlanner.plan(K.input(c, events: [K.dayEvent("2026-12-01", 9000, sample: true)])).days.isEmpty)
    }

    @Test("A day is clamped to what the server accepts, ten times the daily target")
    func cap() throws {
        let c = try K.commitment(daily: 8000)
        let plan = GroupContributionPlanner.plan(K.input(c, events: [K.dayEvent("2026-12-01", 500_000)]))
        #expect(plan.days.first?.value == 80_000)
        let own = K.participation(c, target: 20_000)
        #expect(GroupContributionPlanner.plan(K.input(c, own, events: [K.dayEvent("2026-12-01", 500_000)])).days.first?.value == 200_000)
    }

    @Test("A member's own target decides whether a day was kept")
    func individualTarget() throws {
        let c = try K.commitment(mode: .sideBySide, daily: 8000)
        let p = K.participation(c, target: 3000)
        #expect(GroupContributionPlanner.plan(K.input(c, p, events: [K.dayEvent("2026-12-01", 3500)])).days.first?.completed == true)
    }

    // MARK: Sharing

    @Test("Personal-only sources send a tick on kept days and never a number or a short day")
    func personalOnlyTicks() throws {
        let c = try K.commitment(source: .healthSleep, unit: "hours", category: .sleep, tags: [.sleep], daily: 7)
        let night = { (key: String, hours: Double) in K.dayEvent(key, hours * 3600, source: .healthSleep, unit: .seconds, prefix: "night") }
        let plan = GroupContributionPlanner.plan(K.input(
            c,
            source: .healthSleep,
            events: [night("2026-12-01", 7.5), night("2026-12-02", 5)]
        ))
        #expect(plan.days == [PlannedContributionDay(day: K.day(2026, 12, 1), value: 0, completed: true)])
        // The class also comes from the source alone: active energy toward an ordinary commitment is still a tick.
        let energy = try K.commitment(source: .healthActiveEnergy, unit: "kcal", daily: 300)
        let ticks = GroupContributionPlanner.plan(K.input(
            energy, source: .healthActiveEnergy, events: [K.dayEvent("2026-12-01", 450, source: .healthActiveEnergy, unit: .kilocalories)]
        ))
        #expect(ticks.days == [PlannedContributionDay(day: K.day(2026, 12, 1), value: 0, completed: true)])
    }

    @Test("Completion-only sharing still sends the day; the server hides the amount, totals count it")
    func completionOnlyStillCounts() throws {
        let c = try K.commitment()
        let p = K.participation(c, sharing: .completionOnly)
        #expect(GroupContributionPlanner.plan(K.input(c, p, events: [K.dayEvent("2026-12-01", 5000)])).days.first?.value == 5000)
    }

    @Test("Completion-only outside a shared total sends a kept day with no amount; together still sends it")
    func completionOnlyHidesTheAmountOutsideTogether() throws {
        for mode in [CommitmentMode.sideBySide, .competitive] {
            let c = try K.commitment(mode: mode)
            let p = K.participation(c, sharing: .completionOnly, consent: true)
            let plan = GroupContributionPlanner.plan(K.input(
                c, p, events: [K.dayEvent("2026-12-01", 9000), K.dayEvent("2026-12-02", 3000)]
            ))
            #expect(plan.days == [PlannedContributionDay(day: K.day(2026, 12, 1), value: 0, completed: true)])
        }
        let together = try K.commitment()
        let plan = GroupContributionPlanner.plan(K.input(
            together, K.participation(together, sharing: .completionOnly), events: [K.dayEvent("2026-12-01", 9000)]
        ))
        #expect(plan.days.first?.value == 9000)
    }

    @Test("A 12 km day against a 1 km target keeps the member's progress and is stored at the cap, never refused")
    func overAchieverIsNotSuspicious() throws {
        let c = try K.commitment(source: .healthDistance, unit: "km", daily: 1)
        let km = TrackingEvent(
            sourceID: .healthDistance, dedupKey: "day-2026-12-01", measurement: 12_000, unit: .meters,
            timestamp: K.instant(2026, 12, 1), periodStart: K.instant(2026, 12, 1, 0), periodEnd: K.instant(2026, 12, 1, 23),
            evidence: .deviceCorroborated
        )
        let plan = GroupContributionPlanner.plan(K.input(c, source: .healthDistance, events: [km]))
        #expect(plan.skipped == nil)
        #expect(plan.days.count == 1)
        #expect(plan.days.first?.completed == true)
        #expect(plan.days.first?.value == 10)
    }

    @Test("The sleep kind, as the create flow builds it, feeds from HealthKit-style seconds and ticks only at the threshold")
    func sleepKindFeeds() throws {
        let kind = CommitmentKind.sleep
        #expect(kind.unitLabel == "hours" && kind.defaultDailyTarget == 7 && kind.step == 0.5)
        #expect(kind.isTickOnly && !kind.supportsRanking)
        let c = try K.commitment(
            source: kind.source, unit: kind.unitLabel, category: kind.category, tags: kind.tags, daily: kind.defaultDailyTarget
        )
        let night = { (key: String, hours: Double) in K.dayEvent(key, hours * 3600, source: .healthSleep, unit: .seconds, prefix: "night") }
        let plan = GroupContributionPlanner.plan(K.input(
            c, source: .healthSleep, events: [night("2026-12-01", 7), night("2026-12-02", 1), night("2026-11-30", 6.9)]
        ))
        #expect(plan.days == [PlannedContributionDay(day: K.day(2026, 12, 1), value: 0, completed: true)])
    }

    @Test("Competitive needs the member's consent and a rankable source; collective-only never ranks")
    func competitive() throws {
        let c = try K.commitment(mode: .competitive)
        let events = [K.dayEvent("2026-12-01", 9000)]
        #expect(GroupContributionPlanner.plan(K.input(c, K.participation(c, consent: false), events: events)).skipped == .notRankable)
        #expect(GroupContributionPlanner.plan(K.input(c, K.participation(c, consent: true), events: events)).days.count == 1)
        // The member linked a focus timer (collective-only) to a ranked steps commitment: never an individual ranking.
        let focus = [K.dayEvent("2026-12-01", 9000, source: .focusTimer, unit: .steps)]
        let plan = GroupContributionPlanner.plan(K.input(c, K.participation(c, consent: true), source: .focusTimer, events: focus))
        #expect(plan.days.isEmpty && plan.skipped == .notRankable)
    }

    // MARK: Calendar

    @Test("A 23-hour day keeps its workouts on the right local day (spring forward)")
    func springForward() throws {
        let ny = "America/New_York"
        let c = try K.commitment(
            source: .healthWorkouts, unit: "workouts", daily: 1, start: K.day(2027, 3, 12), end: K.day(2027, 3, 20)
        )
        let p = K.participation(c, zone: ny, joined: K.instant(2027, 3, 12, 0, zone: ny))
        // The day is 23 hours long, so 22h30 after its midnight is 23:30 on the wall clock.
        let late = K.workout("w1", at: K.instant(2027, 3, 14, 22, 30, zone: ny))
        let early = K.workout("w2", at: K.instant(2027, 3, 14, 0, 5, zone: ny))
        let next = K.workout("w3", at: K.instant(2027, 3, 15, 0, 10, zone: ny))
        let now = K.instant(2027, 3, 15, 18, zone: ny)
        let plan = GroupContributionPlanner.plan(K.input(
            c, p, source: .healthWorkouts, events: [late, early, next], eras: [.init(since: .distantPast, timeZoneID: ny)], now: now
        ))
        #expect(plan.days.map(\.day) == [K.day(2027, 3, 14), K.day(2027, 3, 15)])
        #expect(plan.days.map(\.value) == [2, 1])
    }

    @Test("A 25-hour day (fall back) is still one day")
    func fallBack() throws {
        let ny = "America/New_York"
        let c = try K.commitment(source: .healthWorkouts, unit: "workouts", daily: 1, start: K.day(2026, 11, 1), end: K.day(2026, 11, 10))
        let p = K.participation(c, zone: ny, joined: K.instant(2026, 11, 1, 0, zone: ny))
        let events = [
            K.workout("a", at: K.instant(2026, 11, 1, 0, 30, zone: ny)),
            K.workout("b", at: K.instant(2026, 11, 1, 23, 50, zone: ny)),
            K.workout("c", at: K.instant(2026, 11, 2, 0, 5, zone: ny)),
        ]
        let plan = GroupContributionPlanner.plan(K.input(
            c, p, source: .healthWorkouts, events: events, eras: [.init(since: .distantPast, timeZoneID: ny)],
            now: K.instant(2026, 11, 3, 9, zone: ny)
        ))
        #expect(plan.days.map(\.value) == [2, 1])
    }

    @Test("Days measured before a time-zone change stay on the day they were measured in")
    func timeZoneChange() throws {
        let c = try K.commitment(source: .healthWorkouts, unit: "workouts", daily: 1)
        let tokyo = "Asia/Tokyo"
        let la = "America/Los_Angeles"
        // 22:00 on 1 December in Los Angeles is 15:00 on 2 December in Tokyo.
        let before = K.workout("la-run", at: K.instant(2026, 12, 1, 22, zone: la))
        let after = K.workout("tokyo-run", at: K.instant(2026, 12, 3, 8, zone: tokyo))
        let eras = [
            ContributionZoneEra(since: .distantPast, timeZoneID: la),
            ContributionZoneEra(since: K.instant(2026, 12, 2, 12, zone: la), timeZoneID: tokyo),
        ]
        let plan = GroupContributionPlanner.plan(K.input(c, source: .healthWorkouts, events: [before, after], eras: eras))
        #expect(plan.days.map(\.day) == [K.day(2026, 12, 1), K.day(2026, 12, 3)])
        // Planned from the new zone alone, the earlier workout would have moved to 2 December.
        let wrong = GroupContributionPlanner.plan(K.input(
            c, source: .healthWorkouts, events: [before], eras: [.init(since: .distantPast, timeZoneID: tokyo)]
        ))
        #expect(wrong.days.map(\.day) == [K.day(2026, 12, 2)])
    }

    // MARK: Revisions

    @Test("Late data revises a day up or down within seven days, and not after")
    func revisions() throws {
        let c = try K.commitment()
        let ack = ["2026-12-01": AcknowledgedContributionDay(value: 4000, completed: false)]
        func changes(_ amount: Double, today: LocalDay = K.day(2026, 12, 3)) throws -> [PlannedContributionDay] {
            let plan = GroupContributionPlanner.plan(K.input(c, events: [K.dayEvent("2026-12-01", amount)]))
            return GroupContributionPlanner.changes(plan, acknowledged: ack, today: today)
        }
        #expect(try changes(4000).isEmpty)
        #expect(try changes(9000).first?.value == 9000)
        #expect(try changes(2500).first?.value == 2500)
        #expect(try changes(9000, today: K.day(2026, 12, 8)).count == 1)
        #expect(try changes(9000, today: K.day(2026, 12, 9)).isEmpty)
        // A day never sent can still be sent late.
        let plan = GroupContributionPlanner.plan(K.input(c, events: [K.dayEvent("2026-12-01", 100)]))
        #expect(GroupContributionPlanner.changes(plan, acknowledged: [:], today: K.day(2026, 12, 12)).count == 1)
    }

    @Test("Planning is deterministic and the idempotency key is per commitment, user and day")
    func deterministic() throws {
        let c = try K.commitment()
        let events = [K.dayEvent("2026-12-02", 7000), K.dayEvent("2026-12-01", 7000)]
        let first = GroupContributionPlanner.plan(K.input(c, events: events))
        #expect(first == GroupContributionPlanner.plan(K.input(c, events: events.reversed())))
        let contribution = try #require(first.days.first).contribution(commitmentID: c.id, userID: K.user, recordedAt: K.now)
        #expect(contribution.idempotencyKey == "\(c.id)|\(K.user)|2026-12-01")
    }

    @Test("Automatic and manual never both feed one commitment")
    func precedence() {
        let id = GroupCommitmentID()
        let auto = GroupCommitmentTrackingLink(commitmentID: id, userID: K.user, source: .healthSteps)
        let manual = GroupCommitmentTrackingLink(commitmentID: id, userID: K.user, source: nil)
        #expect(GroupContributionPrecedence.allowsAutomatic(auto) && !GroupContributionPrecedence.allowsManual(auto))
        #expect(!GroupContributionPrecedence.allowsAutomatic(manual) && GroupContributionPrecedence.allowsManual(manual))
        #expect(!GroupContributionPrecedence.allowsAutomatic(nil) && GroupContributionPrecedence.allowsManual(nil))
    }

    @Test("Outbox: zone eras are recorded once per change, backoff doubles to a cap, JSON round-trips")
    func outbox() throws {
        var box = GroupContributionOutbox()
        box.recordZone("UTC", at: K.now)
        box.recordZone("UTC", at: K.now.addingTimeInterval(10))
        box.recordZone("Asia/Tokyo", at: K.now.addingTimeInterval(20))
        #expect(box.zoneEras.count == 2 && box.zoneEras[0].since == .distantPast)
        #expect([1, 2, 3, 4].map { GroupContributionOutbox.backoff(afterFailures: $0) } == [60, 120, 240, 480])
        #expect(GroupContributionOutbox.backoff(afterFailures: 50) == 6 * 3600)
        var entry = GroupContributionOutbox.Entry()
        entry.acknowledged["2026-12-01"] = AcknowledgedContributionDay(value: 5, completed: false)
        box.setEntry(entry, for: GroupCommitmentID())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(GroupContributionOutbox.self, from: encoder.encode(box)) == box)
    }
}
