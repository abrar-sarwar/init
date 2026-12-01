import Foundation
import InItFixtures
import Testing
@testable import InItCore

/// Shared builders for the group commitment tests. Time is frozen: Thursday 3 December 2026, 09:00 UTC.
enum CommitmentTestKit {
    static let now = DevelopmentFixtures.referenceDate
    static let today = LocalDay(year: 2026, month: 12, day: 3)
    static let monday = LocalDay(year: 2026, month: 11, day: 30)
    static let circleID = CircleID(UUID(uuidString: "20000000-0000-4000-8000-0000000000aa")!)
    static let owner = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000a1")!)
    static let ana = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000a2")!)
    static let ben = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000a3")!)
    static let cy = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000a4")!)

    static let steps = CommitmentMetric(source: .healthSteps, category: .fitness, unitLabel: "steps")
    static let reading = CommitmentMetric(category: .reading, unitLabel: "days")

    static func commitment(
        mode: CommitmentMode, metric: CommitmentMetric = steps, target: Double = 100, period: TargetPeriod = .overall,
        daily: Double = 10, rest: Int = 1, start: LocalDay = monday, end: LocalDay = monday.adding(days: 13), completedAt: Date? = nil,
        endedAt: Date? = nil, id: GroupCommitmentID = GroupCommitmentID(UUID(uuidString: "40000000-0000-4000-8000-0000000000c1")!)
    ) throws -> GroupCommitment {
        try GroupCommitment(
            id: id, circleID: circleID, creatorID: owner, title: "Test commitment", mode: mode, metric: metric, sharedTarget: target,
            targetPeriod: period, dailyTarget: daily, restDaysPerWeek: rest, startDay: start, endDay: end, completedAt: completedAt,
            endedAt: endedAt, createdAt: now.addingTimeInterval(-86_400 * 5)
        )
    }

    static func person(
        _ user: UserID, in c: GroupCommitment, state: ParticipationState = .joined, zone: String = "UTC", sharing: SharingDetail = .amount,
        consent: Bool = false, own: Double? = nil, hides: Bool = false, deleted: Bool = false, rest: Set<LocalDay> = [],
        pauses: [DaySpan] = [],
        exit: LocalDay? = nil, joined: Date? = nil
    ) -> CommitmentParticipation {
        CommitmentParticipation(
            commitmentID: c.id, userID: user, state: state,
            settings: ParticipationSettings(timeZoneID: zone, sharing: sharing, competitiveConsent: consent, individualDailyTarget: own),
            joinedAt: joined ?? MemberCalendar.startOfDay(monday, timeZoneID: "UTC"), restDays: rest, pauses: pauses, exitDay: exit,
            hidesName: hides, accountDeleted: deleted
        )
    }

    static func contribution(
        _ c: GroupCommitment, _ user: UserID, _ day: LocalDay, _ value: Double, done: Bool = false, at: Date? = nil
    ) -> CommitmentContribution {
        CommitmentContribution(
            commitmentID: c.id, userID: user, day: day, value: value, completed: done,
            recordedAt: at ?? MemberCalendar.startOfDay(day, timeZoneID: "UTC").addingTimeInterval(18 * 3600)
        )
    }

    static func progress(
        _ c: GroupCommitment, _ people: [CommitmentParticipation], _ items: [CommitmentContribution], viewer: UserID = owner,
        hidden: Set<UserID> = [], at: Date = now
    ) -> CommitmentProgress {
        CommitmentEngine.progress(.init(
            commitment: c, participations: people, contributions: items, viewer: viewer, hidden: hidden,
            names: [owner: "Owen", ana: "Ana", ben: "Ben", cy: "Cy"], now: at
        ))
    }
}

@Suite("Local days and member time zones")
struct LocalDayTests {
    @Test("Days round-trip through ordinals, keys and JSON, across leap years")
    func roundTrip() throws {
        for key in ["1970-01-01", "2024-02-29", "2026-12-03", "2100-03-01", "1999-12-31"] {
            let day = try #require(LocalDay(key: key))
            #expect(LocalDay(ordinal: day.ordinal) == day)
            #expect(day.key == key)
            let data = try JSONEncoder().encode(day)
            #expect(try JSONDecoder().decode(LocalDay.self, from: data) == day)
        }
        #expect(LocalDay(year: 2024, month: 2, day: 28).adding(days: 2) == LocalDay(year: 2024, month: 3, day: 1))
        #expect(LocalDay(year: 2025, month: 2, day: 28).adding(days: 1) == LocalDay(year: 2025, month: 3, day: 1))
        #expect(LocalDay(key: "2026-13-01") == nil)
    }

    @Test("Weeks start on Monday")
    func weeks() {
        #expect(CommitmentTestKit.today.weekdayIndex == 3) // Thursday
        #expect(CommitmentTestKit.today.weekStart == CommitmentTestKit.monday)
        #expect(LocalDay(year: 2026, month: 12, day: 6).weekStart == CommitmentTestKit.monday) // Sunday
        #expect(LocalDay(year: 2026, month: 12, day: 7).weekStart == LocalDay(year: 2026, month: 12, day: 7))
    }

    @Test("The same instant is a different day in different zones")
    func zones() {
        let instant = CommitmentTestKit.now // 09:00 UTC Thursday
        #expect(MemberCalendar.localDay(of: instant, timeZoneID: "UTC") == CommitmentTestKit.today)
        #expect(MemberCalendar.localDay(of: instant, timeZoneID: "Pacific/Auckland") == CommitmentTestKit.today) // 22:00 Thursday
        #expect(MemberCalendar.localDay(of: instant, timeZoneID: "Pacific/Kiritimati") == CommitmentTestKit.today) // 23:00
        #expect(MemberCalendar.localDay(of: instant.addingTimeInterval(4 * 3600), timeZoneID: "Pacific/Kiritimati") == CommitmentTestKit
            .today.adding(days: 1))
        #expect(MemberCalendar.localDay(of: instant, timeZoneID: "America/Los_Angeles") == CommitmentTestKit.today) // 01:00 Thursday
        let late = instant.addingTimeInterval(-6 * 3600) // 03:00 UTC
        #expect(MemberCalendar.localDay(of: late, timeZoneID: "America/Los_Angeles") == CommitmentTestKit.today.adding(days: -1))
    }

    @Test("Clock changes make 23-hour and 25-hour days, and days still count once")
    func daylightSaving() {
        let spring = LocalDay(year: 2026, month: 3, day: 8) // New York clocks go forward
        let fall = LocalDay(year: 2026, month: 11, day: 1) // and back
        let zone = "America/New_York"
        let springLength = MemberCalendar.endOfDay(spring, timeZoneID: zone).timeIntervalSince(MemberCalendar.startOfDay(
            spring,
            timeZoneID: zone
        ))
        let fallLength = MemberCalendar.endOfDay(fall, timeZoneID: zone).timeIntervalSince(MemberCalendar.startOfDay(
            fall,
            timeZoneID: zone
        ))
        #expect(springLength == 23 * 3600)
        #expect(fallLength == 25 * 3600)
        // 23:30 local on the spring-forward day is already the 9th in UTC; for the member it is still the 8th.
        let lateSpring = MemberCalendar.startOfDay(spring.adding(days: 1), timeZoneID: zone).addingTimeInterval(-1800)
        #expect(MemberCalendar.localDay(of: lateSpring, timeZoneID: zone) == spring)
        // The two instants an hour apart on the fall-back night are the same local day.
        let first = MemberCalendar.startOfDay(fall, timeZoneID: zone).addingTimeInterval(1.5 * 3600 + 3600 * 22)
        #expect(MemberCalendar.localDay(of: first, timeZoneID: zone) == fall)
        // Day arithmetic never depends on the zone: 7 days after the spring change is the 15th.
        #expect(spring.adding(days: 7) == LocalDay(year: 2026, month: 3, day: 15))
        #expect(spring.weekStart == LocalDay(year: 2026, month: 3, day: 2))
    }

    @Test("A week of daily contributions across a clock change expects exactly seven days")
    func weekAcrossClockChange() throws {
        let start = LocalDay(year: 2026, month: 3, day: 2)
        let c = try CommitmentTestKit.commitment(
            mode: .sideBySide,
            metric: CommitmentTestKit.reading,
            target: 0,
            daily: 1,
            rest: 0,
            start: start,
            end: start.adding(days: 13)
        )
        let now = MemberCalendar.startOfDay(start.adding(days: 7), timeZoneID: "America/New_York").addingTimeInterval(3600)
        let joined = MemberCalendar.startOfDay(start, timeZoneID: "America/New_York")
        let person = CommitmentTestKit.person(CommitmentTestKit.ana, in: c, zone: "America/New_York", joined: joined)
        let items = (0 ..< 7).map { offset in
            CommitmentTestKit.contribution(
                c,
                CommitmentTestKit.ana,
                start.adding(days: offset),
                0,
                done: true,
                at: now.addingTimeInterval(-3600 * Double(7 - offset))
            )
        }
        let result = CommitmentTestKit.progress(c, [person], items, viewer: CommitmentTestKit.ana, at: now)
        let row = try #require(result.row(for: CommitmentTestKit.ana))
        #expect(row.daysExpected == 7)
        #expect(row.daysKept == 7)
    }
}

@Suite("Group commitment modes")
struct GroupCommitmentEngineTests {
    typealias K = CommitmentTestKit

    @Test("Together: members' contributions are summed and each sees the group fraction")
    func togetherSums() throws {
        let c = try K.commitment(mode: .together, target: 100)
        let people = [K.person(K.owner, in: c), K.person(K.ana, in: c), K.person(K.ben, in: c)]
        let items = [
            K.contribution(c, K.owner, K.monday, 20), K.contribution(c, K.ana, K.monday, 25),
            K.contribution(c, K.ben, K.monday, 15), K.contribution(c, K.ana, K.monday.adding(days: 1), 10),
        ]
        let result = K.progress(c, people, items)
        #expect(result.total == 70)
        #expect(abs(result.fraction - 0.7) < 0.0001)
        #expect(result.isComplete == false)
        #expect(result.milestones == [50])
        #expect(result.members.count == 3)
        #expect(result.ranking == nil)
        #expect(result.row(for: K.ana)?.amount == 35)
    }

    @Test("Together: reaching the target is detected from the contributions and sets the instant")
    func togetherCompletes() throws {
        let c = try K.commitment(mode: .together, target: 50)
        let people = [K.person(K.owner, in: c), K.person(K.ana, in: c)]
        let items = [K.contribution(c, K.owner, K.monday, 30), K.contribution(c, K.ana, K.monday, 30)]
        let result = K.progress(c, people, items)
        #expect(result.isComplete)
        #expect(result.fraction == 1)
        #expect(result.completionInstant == items[1].recordedAt)
        #expect(result.status == .completed)
        #expect(result.milestones == [50, 75, 100])
    }

    @Test("Together: a weekly target counts this week only")
    func togetherWeekly() throws {
        let c = try K.commitment(mode: .together, target: 100, period: .weekly, start: K.monday.adding(days: -7))
        let people = [K.person(K.owner, in: c), K.person(K.ana, in: c)]
        let items = [
            K.contribution(c, K.owner, K.monday.adding(days: -3), 80), // last week
            K.contribution(c, K.owner, K.monday, 30), K.contribution(c, K.ana, K.monday.adding(days: 1), 20),
        ]
        let result = K.progress(c, people, items)
        #expect(result.total == 50)
        #expect(result.isComplete == false)
    }

    @Test("Sharing preference: amounts show only for people who chose to share them")
    func sharingPreference() throws {
        let c = try K.commitment(mode: .together, target: 100)
        let people = [
            K.person(K.owner, in: c, sharing: .completionOnly),
            K.person(K.ana, in: c, sharing: .completionOnly),
            K.person(K.ben, in: c, sharing: .amount)
        ]
        let items = [
            K.contribution(c, K.owner, K.monday, 12),
            K.contribution(c, K.ana, K.monday, 14),
            K.contribution(c, K.ben, K.monday, 16)
        ]
        let result = K.progress(c, people, items, viewer: K.owner)
        #expect(result.row(for: K.owner)?.amount == 12) // your own, always
        #expect(result.row(for: K.ana)?.amount == nil)
        #expect(result.row(for: K.ben)?.amount == 16)
        #expect(result.total == 42) // still part of the shared total
    }

    @Test("Side by side: individual targets, rest days, pauses and group consistency")
    func sideBySide() throws {
        let c = try K.commitment(mode: .sideBySide, target: 0, daily: 10, rest: 1)
        let ana = K.person(K.ana, in: c, own: 5, rest: [K.monday.adding(days: 1)])
        let ben = K.person(K.ben, in: c, pauses: [DaySpan(from: K.monday.adding(days: 1), through: K.monday.adding(days: 2))])
        let items = [
            // Ana: own target 5. Kept Monday, Wednesday; rested Tuesday (not expected).
            K.contribution(c, K.ana, K.monday, 6), K.contribution(c, K.ana, K.monday.adding(days: 2), 5),
            // Ben: target 10. Kept Monday; below target Wednesday... paused Tue-Wed so those are not expected.
            K.contribution(c, K.ben, K.monday, 10), K.contribution(c, K.ben, K.monday.adding(days: 2), 3),
        ]
        let result = K.progress(c, [ana, ben], items, viewer: K.ana)
        let a = try #require(result.row(for: K.ana))
        let b = try #require(result.row(for: K.ben))
        #expect(a.daysExpected == 2 && a.daysKept == 2) // Mon, Wed (Tue rest); today (Thu) isn't yet counted
        #expect(b.daysExpected == 1 && b.daysKept == 1) // Mon only
        #expect(result.groupConsistency == 1)
        #expect(result.total == nil)
        #expect(result.keptToday == 0 && result.expectedToday == 2)
        #expect(result.ranking == nil)
    }

    @Test("Rest days beyond the weekly allowance do not hide misses")
    func restAllowance() throws {
        let c = try K.commitment(mode: .sideBySide, target: 0, daily: 1, rest: 1)
        let rest: Set<LocalDay> = [K.monday, K.monday.adding(days: 1), K.monday.adding(days: 2)]
        let result = K.progress(c, [K.person(K.ana, in: c, rest: rest)], [])
        // Three claimed, one allowed: Mon rests; Tue and Wed are expected and missed.
        #expect(result.row(for: K.ana)?.daysExpected == 2)
        #expect(result.row(for: K.ana)?.daysKept == 0)
    }

    @Test("Someone joining mid-way is only expected from the day they joined")
    func lateJoiner() throws {
        let c = try K.commitment(mode: .sideBySide, target: 0, daily: 1)
        let joined = MemberCalendar.startOfDay(K.monday.adding(days: 2), timeZoneID: "UTC").addingTimeInterval(3600)
        let result = K.progress(c, [K.person(K.ana, in: c, joined: joined)], [])
        #expect(result.row(for: K.ana)?.daysExpected == 1) // only Wednesday has finished since they joined
    }

    @Test("Competitive: only people who agreed are ranked, ties share a rank")
    func competitiveRanking() throws {
        let c = try K.commitment(mode: .competitive, target: 0)
        let people = [
            K.person(K.owner, in: c, consent: true), K.person(K.ana, in: c, consent: true), K.person(K.ben, in: c, consent: true),
            K.person(K.cy, in: c, consent: false),
        ]
        let items = [
            K.contribution(c, K.owner, K.monday, 50), K.contribution(c, K.ana, K.monday, 80), K.contribution(c, K.ben, K.monday, 50),
            K.contribution(c, K.cy, K.monday, 500), // never ranked: no consent
        ]
        let ranking = try #require(K.progress(c, people, items).ranking)
        #expect(ranking.count == 3)
        #expect(ranking.first?.userID == K.ana && ranking.first?.rank == 1)
        #expect(ranking.dropFirst().map(\.rank) == [2, 2])
        #expect(!ranking.contains { $0.userID == K.cy })
    }

    @Test("Competitive is refused for weight loss, calorie restriction, sleep and every personal-only metric")
    func competitiveRefusals() throws {
        let refused: [CommitmentMetric] = [
            CommitmentMetric(category: .fitness, tags: [.weightLoss], unitLabel: "kg"),
            CommitmentMetric(category: .fitness, tags: [.calorieRestriction], unitLabel: "kcal"),
            CommitmentMetric(category: .fitness, tags: [.fasting]),
            CommitmentMetric(source: .healthSleep, category: .fitness, unitLabel: "hours"),
            CommitmentMetric(category: .sleep, unitLabel: "hours"),
            CommitmentMetric(source: .healthActiveEnergy, category: .fitness, unitLabel: "kcal"),
            CommitmentMetric(source: .healthStandHours, category: .fitness),
            CommitmentMetric(source: .healthMindfulMinutes, category: .hobby), // collective only
            CommitmentMetric(source: .focusTimer, category: .education), // collective only
            CommitmentMetric(source: .healthSteps, category: .finance), // sensitive category
        ]
        for metric in refused {
            #expect(throws: GroupCommitmentError.self) { _ = try CompetitiveMetric(metric) }
            #expect(throws: GroupCommitmentError.self) { _ = try K.commitment(mode: .competitive, metric: metric) }
            #expect(metric.rankingRefusal != nil)
        }
        // And the allowed ones.
        for metric in [
            K.steps,
            CommitmentMetric(source: .healthWorkouts, category: .fitness),
            CommitmentMetric(source: .healthDistance, category: .fitness)
        ] {
            _ = try CompetitiveMetric(metric)
            #expect(try K.commitment(mode: .competitive, metric: metric).competitiveMetric != nil)
        }
        // Together and side by side on the same sensitive metrics are fine; they are just never ranked.
        let sleep = CommitmentMetric(source: .healthSleep, category: .sleep, tags: [.sleep])
        let together = try K.commitment(mode: .together, metric: sleep, target: 10)
        #expect(together.competitiveMetric == nil)
        #expect(K.progress(together, [K.person(K.owner, in: together)], []).ranking == nil)
    }

    @Test("A competitive commitment on a sensitive metric cannot be revived by decoding")
    func competitiveDecoding() throws {
        let good = try K.commitment(mode: .competitive, metric: K.steps)
        var json = try #require(String(data: JSONEncoder().encode(good), encoding: .utf8))
        #expect((try? JSONDecoder().decode(GroupCommitment.self, from: Data(json.utf8))) != nil)
        json = json.replacingOccurrences(of: "\"healthkit.steps\"", with: "\"healthkit.sleep\"")
        #expect((try? JSONDecoder().decode(GroupCommitment.self, from: Data(json.utf8))) == nil)
    }

    @Test("Personal-only metrics share a tick, never a number, and never add up as values")
    func personalOnly() throws {
        let sleep = CommitmentMetric(source: .healthSleep, category: .sleep, tags: [.sleep], unitLabel: "nights")
        let c = try K.commitment(mode: .together, metric: sleep, target: 4, daily: 1)
        let people = [K.person(K.owner, in: c, sharing: .amount), K.person(K.ana, in: c, sharing: .amount)]
        let items = [
            K.contribution(c, K.owner, K.monday, 0, done: true),
            K.contribution(c, K.ana, K.monday, 0, done: true),
            K.contribution(c, K.ana, K.monday.adding(days: 1), 0, done: false)
        ]
        let result = K.progress(c, people, items)
        #expect(result.totalCountsKeptDays)
        #expect(result.total == 2) // days kept, not hours
        #expect(result.members.allSatisfy { $0.amount == nil })
        // The policy refuses a number outright.
        let participation = K.person(K.owner, in: c)
        let number = K.contribution(c, K.owner, K.monday, 7.5, done: true)
        #expect(throws: GroupCommitmentError.metricNotShareable) {
            _ = try CommitmentPolicy.accepted(number, from: participation, commitment: c, now: K.now)
        }
        _ = try CommitmentPolicy.accepted(
            K.contribution(c, K.owner, K.monday, 0, done: true),
            from: participation,
            commitment: c,
            now: K.now
        )
    }

    @Test("Collective-only metrics add to a total but cannot be ranked")
    func collectiveOnly() throws {
        let focus = CommitmentMetric(source: .focusTimer, category: .education, unitLabel: "minutes")
        #expect(focus.sharing == .collectiveOnly)
        let c = try K.commitment(mode: .together, metric: focus, target: 100)
        let result = K.progress(
            c,
            [K.person(K.owner, in: c), K.person(K.ana, in: c)],
            [K.contribution(c, K.owner, K.monday, 40), K.contribution(c, K.ana, K.monday, 30)]
        )
        #expect(result.total == 70)
        #expect(result.ranking == nil)
        // A together list is never ordered by what people contributed.
        #expect(result.members.map(\.userID) == [K.owner, K.ana].sorted { $0.description < $1.description })
    }

    @Test("Late contributions after the end are ignored, and so are ones after it completed")
    func expiry() throws {
        let c = try K.commitment(mode: .together, target: 1000, start: K.monday.adding(days: -10), end: K.monday.adding(days: -1))
        let people = [K.person(K.owner, in: c, joined: MemberCalendar.startOfDay(K.monday.adding(days: -10), timeZoneID: "UTC"))]
        let onTime = K.contribution(c, K.owner, K.monday.adding(days: -2), 10)
        let lateRecorded = K.contribution(
            c,
            K.owner,
            K.monday.adding(days: -1),
            99,
            at: MemberCalendar.latestEndOfDay(K.monday.adding(days: -1)).addingTimeInterval(60)
        )
        let afterEnd = K.contribution(c, K.owner, K.monday, 99)
        let result = K.progress(c, people, [onTime, lateRecorded, afterEnd])
        #expect(result.total == 10)
        #expect(result.status == .ended)
        // Once complete the state is final: later contributions don't change it, and the stored instant wins.
        let done = try K.commitment(mode: .together, target: 20, completedAt: K.now.addingTimeInterval(-3600))
        let early = K.contribution(done, K.owner, K.monday, 30, at: K.now.addingTimeInterval(-7200))
        let after = K.contribution(done, K.ana, K.monday, 500, at: K.now.addingTimeInterval(-60))
        let final = K.progress(done, [K.person(K.owner, in: done), K.person(K.ana, in: done)], [early, after])
        #expect(final.total == 30)
        #expect(final.isComplete && final.status == .completed)
    }

    @Test("An admin ending a commitment stops what counts at that moment")
    func endedEarly() throws {
        let endedAt = K.now.addingTimeInterval(-86_400)
        let c = try K.commitment(mode: .together, target: 1000, endedAt: endedAt)
        let before = K.contribution(c, K.owner, K.monday, 10, at: endedAt.addingTimeInterval(-60))
        let after = K.contribution(c, K.owner, K.monday.adding(days: 1), 10, at: endedAt.addingTimeInterval(60))
        let result = K.progress(c, [K.person(K.owner, in: c)], [before, after])
        #expect(result.total == 10)
        #expect(result.status == .ended)
    }

    @Test("Sending the same day twice replaces it; it never counts twice")
    func idempotentContributions() throws {
        let c = try K.commitment(mode: .together, target: 100)
        let first = K.contribution(c, K.owner, K.monday, 10, at: K.now.addingTimeInterval(-7200))
        let corrected = K.contribution(c, K.owner, K.monday, 25, at: K.now.addingTimeInterval(-3600))
        #expect(first.idempotencyKey == corrected.idempotencyKey)
        let result = K.progress(c, [K.person(K.owner, in: c)], [first, corrected, first])
        #expect(result.total == 25)
    }

    @Test("Members who leave keep their past in the totals; those who asked are not shown by name")
    func departures() throws {
        let c = try K.commitment(mode: .together, target: 100)
        let gone = K.person(K.ana, in: c, state: .left, hides: true, exit: K.monday.adding(days: 2))
        let leftNamed = K.person(K.ben, in: c, state: .left, exit: K.monday.adding(days: 2))
        let people = [K.person(K.owner, in: c), gone, leftNamed]
        let items = [
            K.contribution(c, K.owner, K.monday, 10), K.contribution(c, K.ana, K.monday, 20), K.contribution(c, K.ben, K.monday, 30),
            K.contribution(c, K.ana, K.monday.adding(days: 3), 99), // after leaving
        ]
        let result = K.progress(c, people, items)
        #expect(result.total == 60)
        let anonymous = result.members.filter { $0.userID == nil }
        #expect(anonymous.count == 1 && anonymous[0].displayName == nil && anonymous[0].amount == nil)
        #expect(result.row(for: K.ben)?.displayName == "Ben")
        #expect(!result.members.contains { $0.displayName == "Ana" })
        // Active members come first.
        #expect(result.members.first?.userID == K.owner)
    }

    @Test("Blocked people are never shown and never counted for the person who sees them, in both directions")
    func blocked() throws {
        let c = try K.commitment(mode: .together, target: 100)
        let people = [K.person(K.owner, in: c), K.person(K.ana, in: c), K.person(K.ben, in: c)]
        let items = [
            K.contribution(c, K.owner, K.monday, 10),
            K.contribution(c, K.ana, K.monday, 40),
            K.contribution(c, K.ben, K.monday, 25)
        ]
        var book = BlockBook()
        book.setBlocked(true, user: K.ana, by: K.owner)
        book.setBlocked(true, user: K.owner, by: K.ben) // Ben blocked the viewer
        let mine = K.progress(c, people, items, viewer: K.owner, hidden: book.hidden(from: K.owner))
        #expect(mine.total == 10)
        #expect(mine.members.map(\.userID) == [K.owner])
        // Cy, who blocked nobody, still sees all three.
        let cy = K.person(K.cy, in: c)
        let theirs = K.progress(c, people + [cy], items, viewer: K.cy, hidden: book.hidden(from: K.cy))
        #expect(theirs.total == 75)
    }

    @Test("Deleted accounts are excluded entirely")
    func deleted() throws {
        let c = try K.commitment(mode: .competitive, target: 0)
        let people = [K.person(K.owner, in: c, consent: true), K.person(K.ana, in: c, consent: true, deleted: true)]
        let result = K.progress(c, people, [K.contribution(c, K.owner, K.monday, 5), K.contribution(c, K.ana, K.monday, 500)])
        #expect(result.members.count == 1)
        #expect(result.ranking?.map(\.userID) == [K.owner])
    }

    @Test("A member's own time zone decides which day a contribution belongs to")
    func memberLocalDays() throws {
        let c = try K.commitment(mode: .sideBySide, target: 0, daily: 1)
        // Auckland is a day ahead of Los Angeles at the same instant; both kept "today" in their own day.
        let now = DevelopmentFixtures.referenceDate.addingTimeInterval(6 * 3600) // 15:00 UTC Thursday = 04:00 Friday in Auckland
        let auckland = K.person(K.ana, in: c, zone: "Pacific/Auckland")
        let la = K.person(K.ben, in: c, zone: "America/Los_Angeles")
        let items = [
            K.contribution(c, K.ana, K.today.adding(days: 1), 0, done: true, at: now),
            K.contribution(c, K.ben, K.today, 0, done: true, at: now)
        ]
        let result = K.progress(c, [auckland, la], items, at: now)
        #expect(result.row(for: K.ana)?.keptToday == true) // Auckland's today is Friday
        #expect(result.row(for: K.ben)?.keptToday == true) // LA's today is Thursday
        #expect(result.keptToday == 2 && result.expectedToday == 2)
    }

    @Test("Contributions for a member's future are not counted")
    func futureDays() throws {
        let c = try K.commitment(mode: .together, target: 100)
        let result = K.progress(c, [K.person(K.owner, in: c)], [K.contribution(c, K.owner, K.today.adding(days: 2), 50)])
        #expect(result.total == 0)
    }

    @Test("Aggregate totals from the server are used when amounts are withheld")
    func aggregateFromServer() throws {
        let c = try K.commitment(mode: .together, target: 100)
        let masked = K.contribution(c, K.ana, K.monday, 0, done: true)
        let result = CommitmentEngine.progress(.init(
            commitment: c, participations: [K.person(K.owner, in: c), K.person(K.ana, in: c, sharing: .completionOnly)],
            contributions: [masked], viewer: K.owner, now: K.now, aggregateTotal: 60
        ))
        #expect(result.total == 60 && abs(result.fraction - 0.6) < 0.0001)
        #expect(result.row(for: K.ana)?.amount == nil && result.row(for: K.ana)?.daysKept == 1)
    }
}
