import Foundation
import InItCore
import Testing

@Suite("Commitment periods, schedules and completion records")
struct CommitmentCalendarTests {
    private static let newYork = TimeZone(identifier: "America/New_York")!
    private static let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    private static func gregorian(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 1
        return calendar
    }

    /// The device: a Sunday-first calendar in New York.
    private let device = CommitmentCalendar(calendar: gregorian(newYork))
    private let owner = UserID()

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, zone: TimeZone = newYork) -> Date {
        Self.gregorian(zone).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func goal(
        _ metric: GoalMetric = .completion,
        _ value: Double = 1,
        _ cadence: GoalCadence = .daily,
        start: Date? = nil,
        schedule: GoalSchedule? = nil
    ) -> Goal {
        Goal(
            ownerID: owner, title: "Commitment", category: .fitness,
            target: GoalTarget(metric: metric, value: value, cadence: cadence),
            createdAt: start ?? at(2026, 11, 1, 8), schedule: schedule
        )
    }

    private func entry(_ goal: Goal, _ value: Double, _ date: Date) -> ProgressEntry {
        ProgressEntry(goalID: goal.id, value: value, recordedAt: date)
    }

    /// What a repository does with an entry: replace by identifier.
    private func recording(_ entry: ProgressEntry, into entries: [ProgressEntry]) -> [ProgressEntry] {
        entries.filter { $0.id != entry.id } + [entry]
    }

    // MARK: Periods

    @Test("Each cadence has a period with a calendar name, and neighbouring periods meet exactly")
    func periods() throws {
        let noon = at(2026, 12, 1)
        let day = device.period(for: goal(), containing: noon)
        #expect(day.kind == .day && day.key == "d:2026-12-01")
        #expect(day.start == at(2026, 12, 1, 0) && day.end == at(2026, 12, 2, 0))
        #expect(day.contains(day.start) && !day.contains(at(2026, 12, 2, 0)), "the end belongs to the next day")

        // 1 December 2026 is a Tuesday; this calendar's week starts on Sunday the 29th.
        let week = device.period(for: goal(.count(unitLabel: "runs"), 3, .weekly), containing: noon)
        #expect(week.kind == .week && week.key == "w:2026-11-29")
        #expect(week.start == at(2026, 11, 29, 0) && week.end == at(2026, 12, 6, 0))

        let month = device.period(for: goal(.quantity(unitLabel: "km"), 80, .monthly), containing: noon)
        #expect(month.kind == .month && month.key == "m:2026-12")
        #expect(month.start == at(2026, 12, 1, 0) && month.end == at(2027, 1, 1, 0))

        let once = goal(.quantity(unitLabel: "pages"), 300, .total(deadline: at(2026, 12, 31)))
        let whole = device.period(for: once, containing: noon)
        #expect(whole.kind == .whole && whole.key == "whole" && whole.start == once.startDate && whole.end == at(2026, 12, 31))
        #expect(device.period(before: whole, for: once) == nil && device.period(after: whole, for: once) == nil)

        let daily = goal()
        let before = try #require(device.period(before: day, for: daily))
        let after = try #require(device.period(after: day, for: daily))
        #expect(before.key == "d:2026-11-30" && before.end == day.start)
        #expect(after.key == "d:2026-12-02" && after.start == day.end)
        let monthly = goal(.completion, 1, .monthly)
        #expect(device.period(before: month, for: monthly)?.key == "m:2026-11")
        #expect(device.period(after: month, for: monthly)?.key == "m:2027-01", "December rolls into the next year")
    }

    @Test("A day is a calendar day through a daylight-saving change, not twenty-four hours")
    func daylightSaving() throws {
        let daily = goal(start: at(2026, 1, 1))
        // Clocks go back on 1 November 2026: the day lasts 25 hours.
        let long = device.period(for: daily, containing: at(2026, 11, 1, 12))
        let longEnd = try #require(long.end)
        #expect(longEnd.timeIntervalSince(long.start) == TimeInterval(25 * 3600))
        #expect(long.key == "d:2026-11-01")
        #expect(device.period(for: daily, containing: at(2026, 11, 1, 23, 30)).key == "d:2026-11-01", "late evening is still the same day")
        #expect(try device.period(for: daily, containing: #require(long.end)).key == "d:2026-11-02")
        // Clocks go forward on 8 March 2026: the day lasts 23 hours and still ends at midnight.
        let short = device.period(for: daily, containing: at(2026, 3, 8, 12))
        let shortEnd = try #require(short.end)
        #expect(shortEnd.timeIntervalSince(short.start) == TimeInterval(23 * 3600))
        #expect(short.end == at(2026, 3, 9, 0))
        // A check-off late on the long day locks that day and nothing else.
        let done = [device.checkOff(for: daily, at: at(2026, 11, 1, 23, 30))]
        #expect(device.status(for: daily, entries: done, asOf: at(2026, 11, 1, 23, 45)).isComplete)
        #expect(device.status(for: daily, entries: done, asOf: at(2026, 11, 2, 0, 5)).state == .open, "the next day opens at midnight")
    }

    @Test("A goal keeps its own time zone: moving the device moves no boundary and opens no day twice")
    func timeZones() {
        let travelling = goal(start: at(2026, 11, 1), schedule: GoalSchedule(timeZoneIdentifier: "America/New_York"))
        let instant = at(2026, 12, 1, 22) // 10pm in New York is already noon on the 2nd in Tokyo.
        let abroad = CommitmentCalendar(calendar: Self.gregorian(Self.tokyo))
        #expect(device.period(for: travelling, containing: instant).key == "d:2026-12-01")
        #expect(abroad.period(for: travelling, containing: instant) == device.period(for: travelling, containing: instant))
        #expect(abroad.dayKey(instant, for: travelling) == "2026-12-01")

        // Checked off at home; the phone then lands in Tokyo, where it is already "tomorrow".
        let done = [device.checkOff(for: travelling, at: instant)]
        let afterLanding = abroad.status(for: travelling, entries: done, asOf: instant.addingTimeInterval(600))
        #expect(afterLanding.isComplete && !afterLanding.acceptsCompletion, "the same day is still done")
        #expect(
            abroad.checkOff(for: travelling, at: instant.addingTimeInterval(600)).id == done[0].id,
            "and a second press is the same entry"
        )
        #expect(afterLanding.nextCommitment == at(2026, 12, 2, 0), "the next day opens at the goal's midnight, not the device's")

        // A goal with no zone of its own follows the device, and its day key is still one per date.
        let local = goal(start: at(2026, 11, 1))
        #expect(device.period(for: local, containing: instant).key == "d:2026-12-01")
        #expect(abroad.period(for: local, containing: instant).key == "d:2026-12-02")
        let first = device.checkOff(for: local, at: instant)
        let second = abroad.checkOff(for: local, at: instant.addingTimeInterval(600))
        #expect(first.id != second.id, "a different calendar date is a different commitment")
        #expect(abroad.checkOff(for: local, at: instant.addingTimeInterval(7200)).id == second.id, "but each date is answered once")
        // An unknown zone name is ignored rather than trusted.
        let odd = goal(schedule: GoalSchedule(timeZoneIdentifier: "Nowhere/Invented"))
        #expect(device.period(for: odd, containing: instant).key == "d:2026-12-01")
    }

    // MARK: Schedules

    @Test("Chosen weekdays, an every-n-days rhythm and an end date decide which days are scheduled")
    func schedules() {
        // Monday, Wednesday, Friday.
        let weekdays = goal(start: at(2026, 11, 30), schedule: GoalSchedule(weekdays: [2, 4, 6]))
        #expect(device.isScheduled(weekdays, on: at(2026, 11, 30)), "Monday")
        #expect(
            !device.isScheduled(weekdays, on: at(2026, 12, 1)) && device.isRestDay(weekdays, on: at(2026, 12, 1)),
            "Tuesday is a rest day"
        )
        #expect(device.isScheduled(weekdays, on: at(2026, 12, 2)))
        #expect(device.nextCommitment(for: weekdays, after: at(2026, 12, 4)) == at(2026, 12, 7, 0), "Friday's next is Monday")
        #expect(!device.isActive(weekdays, on: at(2026, 11, 29)), "before the start day nothing applies")
        #expect(!device.isRestDay(weekdays, on: at(2026, 11, 29)))

        let everyThird = goal(start: at(2026, 12, 1), schedule: GoalSchedule(dayInterval: 3))
        let scheduled = (1 ... 10).filter { device.isScheduled(everyThird, on: at(2026, 12, $0)) }
        #expect(scheduled == [1, 4, 7, 10])
        #expect(device.nextCommitment(for: everyThird, after: at(2026, 12, 1)) == at(2026, 12, 4, 0))

        let ending = goal(start: at(2026, 12, 1), schedule: GoalSchedule(endDate: at(2026, 12, 3, 9)))
        #expect(device.isScheduled(ending, on: at(2026, 12, 3, 23)), "the end date is the last day, all of it")
        #expect(!device.isActive(ending, on: at(2026, 12, 4)))
        #expect(device.nextCommitment(for: ending, after: at(2026, 12, 3)) == nil, "nothing opens after the end")
        #expect(device.status(for: ending, entries: [], asOf: at(2026, 12, 4)).state == .ended)

        let future = goal(start: at(2026, 12, 10))
        let waiting = device.status(for: future, entries: [], asOf: at(2026, 12, 1))
        #expect(waiting.state == .notStarted && !waiting.acceptsCompletion && !waiting.acceptsProgress)
        #expect(waiting.nextCommitment == at(2026, 12, 10, 0))

        // Weekly and monthly goals are on for the whole of every period they run.
        let weekly = goal(.count(unitLabel: "runs"), 3, .weekly, schedule: GoalSchedule(weekdays: [2]))
        #expect(device.isScheduled(weekly, on: at(2026, 12, 1)) && !device.isRestDay(weekly, on: at(2026, 12, 1)))
        #expect(device.nextCommitment(for: weekly, after: at(2026, 12, 1)) == at(2026, 12, 6, 0))
        #expect(device.nextCommitment(for: goal(.completion, 1, .monthly), after: at(2026, 12, 1)) == at(2027, 1, 1, 0))
        #expect(device.nextCommitment(for: goal(.completion, 1, .total(deadline: nil)), after: at(2026, 12, 1)) == nil)
    }

    @Test("Schedules read back what they wrote, ignore out-of-range values, and older goals load without one")
    func scheduleStorage() throws {
        let schedule = GoalSchedule(
            weekdays: [0, 2, 4, 9], dayInterval: 400, endDate: at(2027, 1, 1),
            reminders: [ReminderTime(hour: 25, minute: 70), ReminderTime(hour: 7, minute: 30), ReminderTime(hour: 7, minute: 30)],
            timeZoneIdentifier: "Europe/London"
        )
        #expect(schedule.weekdays == [2, 4], "weekdays outside 1...7 are dropped")
        #expect(schedule.dayInterval == GoalSchedule.maximumDayInterval)
        #expect(
            schedule.reminders == [ReminderTime(hour: 7, minute: 30), ReminderTime(hour: 23, minute: 59)],
            "sorted, deduplicated, in range"
        )
        #expect(schedule.hasRestDays && !schedule.isDefault)
        #expect(GoalSchedule().isDefault && GoalSchedule(weekdays: [1, 2, 3, 4, 5, 6, 7]).isDefault)
        #expect(GoalSchedule(dayInterval: 1).dayInterval == nil, "every day needs no interval")
        let restored = try JSONDecoder().decode(GoalSchedule.self, from: JSONEncoder().encode(schedule))
        #expect(restored == schedule)
        #expect(try JSONDecoder().decode(GoalSchedule.self, from: Data("{}".utf8)).isDefault)

        var scheduled = goal(schedule: schedule)
        scheduled.schedule?.timeZoneIdentifier = "Asia/Tokyo"
        let round = try JSONDecoder().decode(Goal.self, from: JSONEncoder().encode(scheduled))
        #expect(round == scheduled && round.schedule?.timeZone == Self.tokyo)
        // A goal saved before schedules existed has no such key.
        var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(goal())) as? [String: Any])
        legacy.removeValue(forKey: "schedule")
        let old = try JSONDecoder().decode(Goal.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(old.schedule == nil)
        // The monthly cadence stores and loads like the others.
        let monthly = goal(.completion, 1, .monthly)
        #expect(try JSONDecoder().decode(Goal.self, from: JSONEncoder().encode(monthly)).target.cadence == .monthly)
        #expect(GoalCadence.monthly.isRecurring)
    }

    // MARK: Yes/no commitments

    @Test("A yes/no commitment is answered once per scheduled day, however many times it is sent")
    func dailyLocking() {
        let gym = goal(start: at(2026, 11, 30), schedule: GoalSchedule(weekdays: [2, 3, 4, 5, 6]))
        let morning = at(2026, 12, 1, 7)
        var entries: [ProgressEntry] = []
        let before = device.status(for: gym, entries: entries, asOf: morning)
        #expect(before.state == .open && before.acceptsCompletion && before.isBinary && before.remaining == 1)

        entries = recording(device.checkOff(for: gym, at: morning), into: entries)
        let after = device.status(for: gym, entries: entries, asOf: morning.addingTimeInterval(60))
        #expect(after.isComplete && !after.acceptsCompletion && !after.acceptsProgress)
        #expect(after.completedAt == morning && after.remaining == 0 && after.fraction == 1)
        #expect(after.nextCommitment == at(2026, 12, 2, 0), "tomorrow, at midnight in the goal's calendar")

        // A second press, a retry, another device and a relaunch all send the same entry.
        for later: TimeInterval in [60, 3600, 32_400] {
            entries = recording(device.checkOff(for: gym, at: morning.addingTimeInterval(later)), into: entries)
        }
        #expect(entries.count == 1, "one check-off for the day")
        #expect(device.status(for: gym, entries: entries, asOf: at(2026, 12, 1, 20)).accumulated == 1)

        // Anything else that would answer the same day again is recognised before it is written.
        let imported = ProgressEntry(goalID: gym.id, value: 1, recordedAt: at(2026, 12, 1, 18), source: .healthKit)
        #expect(device.repeatsCompletion(imported, for: gym, existing: entries))
        #expect(!device.repeatsCompletion(entries[0], for: gym, existing: entries), "the entry that did it is not a repeat of itself")
        let tomorrow = ProgressEntry(goalID: gym.id, value: 1, recordedAt: at(2026, 12, 2, 18), source: .healthKit)
        #expect(!device.repeatsCompletion(tomorrow, for: gym, existing: entries))
        let measured = goal(.duration, 3600)
        #expect(!device.repeatsCompletion(entry(measured, 600, morning), for: measured, existing: [entry(measured, 3600, morning)]))

        // Saturday is a rest day: nothing to answer, and Monday is named as what comes next.
        let saturday = device.status(for: gym, entries: entries, asOf: at(2026, 12, 5, 10))
        #expect(saturday.state == .restDay && !saturday.acceptsCompletion)
        #expect(saturday.nextCommitment == at(2026, 12, 7, 0))
    }

    @Test("At the end of a period the next one opens by the calendar, with nothing left running in between")
    func rollover() {
        let daily = goal(start: at(2026, 11, 1))
        let done = [device.checkOff(for: daily, at: at(2026, 12, 1, 23, 50))]
        #expect(device.status(for: daily, entries: done, asOf: at(2026, 12, 1, 23, 59)).isComplete)
        // Ten minutes after the check-off, not twenty-four hours: the calendar turned over.
        let next = device.status(for: daily, entries: done, asOf: at(2026, 12, 2, 0, 0))
        #expect(next.state == .open && next.acceptsCompletion && next.period.key == "d:2026-12-02")
        // The app was closed for nine days. Asking again simply gives the current day.
        #expect(device.status(for: daily, entries: done, asOf: at(2026, 12, 10, 15)).period.key == "d:2026-12-10")

        let weekly = goal(.count(unitLabel: "runs"), 2, .weekly)
        let runs = [entry(weekly, 1, at(2026, 12, 1)), entry(weekly, 1, at(2026, 12, 5, 23, 30))]
        #expect(device.status(for: weekly, entries: runs, asOf: at(2026, 12, 5, 23, 59)).isComplete)
        let newWeek = device.status(for: weekly, entries: runs, asOf: at(2026, 12, 6, 0, 0))
        #expect(newWeek.state == .open && newWeek.accumulated == 0 && newWeek.period.key == "w:2026-12-06")

        let monthly = goal(.quantity(unitLabel: "km"), 50, .monthly)
        let distance = [entry(monthly, 50, at(2026, 12, 31, 22))]
        #expect(device.status(for: monthly, entries: distance, asOf: at(2026, 12, 31, 23)).isComplete)
        let january = device.status(for: monthly, entries: distance, asOf: at(2027, 1, 1, 0, 0))
        #expect(january.state == .open && january.period.key == "m:2027-01" && january.nextCommitment == at(2027, 2, 1, 0))
    }

    // MARK: Measured commitments

    @Test("A measured goal takes as many real entries as there are, and is complete once")
    func measuredGoals() {
        let study = goal(.duration, 60 * 60, start: at(2026, 11, 1))
        var entries = [entry(study, 20 * 60, at(2026, 12, 1, 9))]
        let partial = device.status(for: study, entries: entries, asOf: at(2026, 12, 1, 10))
        #expect(partial.state == .partial && partial.accumulated == 1200 && partial.remaining == 2400 && !partial.isBinary)
        #expect(partial.acceptsProgress && !partial.acceptsCompletion && partial.completedAt == nil)
        entries.append(entry(study, 25 * 60, at(2026, 12, 1, 13)))
        entries.append(entry(study, 15 * 60, at(2026, 12, 1, 17)))
        let complete = device.status(for: study, entries: entries, asOf: at(2026, 12, 1, 18))
        #expect(complete.isComplete && complete.completedAt == at(2026, 12, 1, 17), "complete from the entry that reached the target")
        #expect(complete.acceptsProgress, "more real activity can still be logged")
        // An extra session stays in the history and changes neither when it was completed nor how often.
        entries.append(entry(study, 30 * 60, at(2026, 12, 1, 21)))
        let extra = device.status(for: study, entries: entries, asOf: at(2026, 12, 1, 22))
        #expect(extra.accumulated == 5400 && extra.completedAt == at(2026, 12, 1, 17) && extra.fraction == 1 && extra.remaining == 0)
        #expect(device.completions(for: study, entries: entries, asOf: at(2026, 12, 1, 22)).count == 1)
        // Entries from before the goal started, or dated in the future, count for nothing.
        let stray = [entry(study, 4000, at(2026, 10, 1)), entry(study, 4000, at(2026, 12, 2, 9))]
        #expect(device.status(for: study, entries: stray, asOf: at(2026, 12, 1, 22)).state == .open)
    }

    // MARK: History

    @Test("A daily goal's calendar tells completed, partial, rest, missed, upcoming and today apart")
    func dailyHistory() {
        // Weekdays only, 20 pages a day, started Monday 23 November.
        let reading = goal(.quantity(unitLabel: "pages"), 20, start: at(2026, 11, 23, 8), schedule: GoalSchedule(weekdays: [2, 3, 4, 5, 6]))
        let entries = [
            entry(reading, 20, at(2026, 11, 23, 20)), // Monday: done
            entry(reading, 8, at(2026, 11, 24, 20)), // Tuesday: some
            entry(reading, 12, at(2026, 11, 28, 11)), // Saturday, a rest day: some
            entry(reading, 25, at(2026, 11, 29, 11)), // Sunday, a rest day: a full day's worth
        ]
        let now = at(2026, 12, 1, 9)
        let days = device.days(
            for: reading, entries: entries, in: DateInterval(start: at(2026, 11, 22, 0), end: at(2026, 12, 4, 0)), asOf: now
        )
        let states = Dictionary(uniqueKeysWithValues: days.map { ($0.key, $0.state) })
        #expect(days.count == 12)
        #expect(states["2026-11-22"] == .outside, "before the goal started")
        #expect(states["2026-11-23"] == .completed)
        #expect(states["2026-11-24"] == .partial)
        #expect(states["2026-11-25"] == .missed, "a scheduled day with nothing logged")
        #expect(states["2026-11-28"] == .partial, "reading on a rest day is still shown")
        #expect(states["2026-11-29"] == .completed)
        #expect(states["2026-11-30"] == .missed)
        #expect(states["2026-12-01"] == .open, "today, nothing yet")
        #expect(states["2026-12-02"] == .upcoming)
        #expect(days.first { $0.isToday }?.key == "2026-12-01")
        #expect(days.first { $0.key == "2026-11-24" }?.amount == 8)
        let saturday = device.days(
            for: reading,
            entries: [],
            in: DateInterval(start: at(2026, 12, 5, 0), end: at(2026, 12, 6, 0)),
            asOf: now
        )
        #expect(saturday.map(\.state) == [.rest])

        // As periods: rest days nobody was asked to keep are left out unless something happened on them.
        let periods = device.periods(
            for: reading, entries: entries, in: DateInterval(start: at(2026, 11, 23, 0), end: at(2026, 12, 2, 0)), asOf: now
        )
        #expect(periods.map(\.period.key) == [
            "d:2026-11-23", "d:2026-11-24", "d:2026-11-25", "d:2026-11-26", "d:2026-11-27", "d:2026-11-28", "d:2026-11-29",
            "d:2026-11-30", "d:2026-12-01",
        ])
        #expect(periods.map(\.state) == [.completed, .partial, .missed, .missed, .missed, .partial, .completed, .missed, .open])
    }

    @Test("A weekly or monthly goal has no daily misses: days show activity, periods show how the week went")
    func weeklyAndMonthlyHistory() {
        let runs = goal(.count(unitLabel: "runs"), 3, .weekly, start: at(2026, 11, 8, 8))
        let entries = [
            entry(runs, 1, at(2026, 11, 9)), entry(runs, 1, at(2026, 11, 11)), entry(runs, 1, at(2026, 11, 13)), // week of the 8th: done
            entry(runs, 1, at(2026, 11, 14)), // a fourth run the same week
            entry(runs, 1, at(2026, 11, 17)), // week of the 15th: one of three
            entry(runs, 1, at(2026, 11, 30)), // this week so far
        ]
        let now = at(2026, 12, 1, 9)
        let periods = device.periods(
            for: runs,
            entries: entries,
            in: DateInterval(start: at(2026, 11, 8, 0), end: at(2026, 12, 13, 0)),
            asOf: now
        )
        #expect(periods.map(\.period.key) == ["w:2026-11-08", "w:2026-11-15", "w:2026-11-22", "w:2026-11-29", "w:2026-12-06"])
        #expect(periods.map(\.state) == [.completed, .partial, .missed, .partial, .upcoming])
        #expect(periods[0].accumulated == 4 && periods[0].target == 3)

        let days = device.days(for: runs, entries: entries, in: DateInterval(start: at(2026, 11, 8, 0), end: at(2026, 12, 3, 0)), asOf: now)
        let states = Dictionary(uniqueKeysWithValues: days.map { ($0.key, $0.state) })
        #expect(states["2026-11-09"] == .partial && states["2026-11-11"] == .partial)
        #expect(states["2026-11-13"] == .completed, "the run that reached three")
        #expect(states["2026-11-14"] == .completed, "a run in a week that is already complete")
        #expect(states["2026-11-10"] == .quiet, "a day without a run is not a miss")
        #expect(states["2026-11-24"] == .quiet)
        #expect(states["2026-12-01"] == .open && states["2026-12-02"] == .quiet)

        let savings = goal(.quantity(unitLabel: "dollars"), 200, .monthly, start: at(2026, 10, 1, 8))
        let deposits = [entry(savings, 200, at(2026, 10, 20)), entry(savings, 50, at(2026, 12, 1, 8))]
        let months = device.periods(
            for: savings,
            entries: deposits,
            in: DateInterval(start: at(2026, 10, 1, 0), end: at(2027, 1, 1, 0)),
            asOf: now
        )
        #expect(months.map(\.period.key) == ["m:2026-10", "m:2026-11", "m:2026-12"])
        #expect(months.map(\.state) == [.completed, .missed, .partial])
    }

    // MARK: Completion records

    @Test("A period is recorded as complete once: corrections, retries and clock changes add nothing")
    func completionRecords() throws {
        let study = goal(.duration, 3600, start: at(2026, 11, 1))
        let first = entry(study, 3600, at(2026, 12, 1, 10))
        var entries = [first]
        var book = CompletionBook()
        let now = at(2026, 12, 1, 11)
        let earned = book.record(device.completions(for: study, entries: entries, asOf: now))
        #expect(earned.map(\.periodKey) == ["d:2026-12-01"] && earned[0].completedAt == first.recordedAt)
        #expect(book.completions(for: study.id).count == 1)

        // Settling again (a retry, a relaunch, a second device with the same data) records nothing new.
        #expect(book.record(device.completions(for: study, entries: entries, asOf: now.addingTimeInterval(60))).isEmpty)

        // A correction: the entry is removed and logged again with the right amount. The day shows
        // what is true now, and the completion that was already recorded is neither lost nor doubled.
        entries = []
        #expect(device.status(for: study, entries: entries, asOf: now).state == .open, "what the goal shows follows the entries")
        #expect(book.record(device.completions(for: study, entries: entries, asOf: now)).isEmpty)
        entries = [entry(study, 4200, at(2026, 12, 1, 10, 30))]
        #expect(book.record(device.completions(for: study, entries: entries, asOf: now)).isEmpty, "the same day cannot be completed twice")
        let kept = try #require(book.completion(goalID: study.id, periodKey: "d:2026-12-01"))
        #expect(kept.completedAt == first.recordedAt && kept.recordedAt == now, "the first record stands as written")

        // The device is flown to Tokyo, or its zone is changed by hand: the goal keeps its own day.
        let zoned = goal(.completion, 1, start: at(2026, 11, 1), schedule: GoalSchedule(timeZoneIdentifier: "America/New_York"))
        let abroad = CommitmentCalendar(calendar: Self.gregorian(Self.tokyo))
        let checked = [device.checkOff(for: zoned, at: at(2026, 12, 1, 22))]
        #expect(book.record(device.completions(for: zoned, entries: checked, asOf: at(2026, 12, 1, 22))).count == 1)
        #expect(book.record(abroad.completions(for: zoned, entries: checked, asOf: at(2026, 12, 1, 23))).isEmpty)
        // The clock is set back a day: yesterday is already recorded, so nothing is earned again.
        #expect(book.record(device.completions(for: zoned, entries: checked, asOf: at(2026, 12, 1, 22, 30))).isEmpty)

        // A genuine correction to an earlier day (forgot to log Sunday) completes that day, once.
        let late = entries + [entry(study, 3600, at(2026, 11, 29, 16))]
        #expect(book.record(device.completions(for: study, entries: late, asOf: now)).map(\.periodKey) == ["d:2026-11-29"])
        #expect(book.record(device.completions(for: study, entries: late, asOf: now)).isEmpty)

        // Storage round trip, and a deleted goal takes its records with it.
        let restored = try JSONDecoder().decode(CompletionBook.self, from: JSONEncoder().encode(book))
        #expect(restored == book)
        book.removeAll(for: study.id)
        #expect(book.completions(for: study.id).isEmpty && book.completions(for: zoned.id).count == 1)
        #expect(try JSONDecoder().decode(CompletionBook.self, from: Data("{}".utf8)).records.isEmpty)
    }

    @Test("Weekly, monthly and one-time goals complete once per period, and never outside their dates")
    func completionsAcrossCadences() {
        let runs = goal(.count(unitLabel: "runs"), 2, .weekly, start: at(2026, 11, 8, 8))
        let entries = [
            entry(runs, 1, at(2026, 11, 9)), entry(runs, 1, at(2026, 11, 12)), entry(runs, 1, at(2026, 11, 13)),
            entry(runs, 1, at(2026, 11, 16)),
        ]
        let weekly = device.completions(for: runs, entries: entries, asOf: at(2026, 12, 1))
        #expect(weekly.map(\.periodKey) == ["w:2026-11-08"], "three runs in a two-run week is one completed week")
        #expect(weekly[0].completedAt == at(2026, 11, 12), "from the run that reached the target")

        let monthly = goal(.completion, 1, .monthly, start: at(2026, 10, 1, 8))
        let checks = [device.checkOff(for: monthly, at: at(2026, 10, 9)), device.checkOff(for: monthly, at: at(2026, 12, 1, 8))]
        #expect(device.completions(for: monthly, entries: checks, asOf: at(2026, 12, 1, 9)).map(\.periodKey) == ["m:2026-10", "m:2026-12"])
        #expect(device.checkOff(for: monthly, at: at(2026, 12, 20)).id == checks[1].id, "one check-off per month")

        let book = goal(.quantity(unitLabel: "pages"), 300, .total(deadline: at(2026, 12, 20)), start: at(2026, 11, 1, 8))
        let pages = [entry(book, 200, at(2026, 11, 20)), entry(book, 100, at(2026, 12, 10)), entry(book, 50, at(2026, 12, 25))]
        let once = device.completions(for: book, entries: pages, asOf: at(2026, 12, 30))
        #expect(once.map(\.periodKey) == ["whole"] && once[0].completedAt == at(2026, 12, 10))
        let late = [entry(book, 300, at(2026, 12, 25))]
        #expect(device.completions(for: book, entries: late, asOf: at(2026, 12, 30)).isEmpty, "after the deadline is not within the goal")
        #expect(device.status(for: book, entries: late, asOf: at(2026, 12, 30)).state == .ended)
        #expect(device.status(for: book, entries: pages, asOf: at(2026, 12, 30)).isComplete, "a target reached in time stays reached")
        #expect(device.day(for: book, entries: pages, on: at(2026, 12, 10), asOf: at(2026, 12, 30))?.state == .completed)
        #expect(device.day(for: book, entries: pages, on: at(2026, 12, 25), asOf: at(2026, 12, 30))?.state == .outside)
    }

    // MARK: The progression engine

    @Test("The progression engine counts by the goal's calendar: months, the goal's zone, and rest days that don't end a run")
    func engineUsesTheGoalCalendar() {
        let engine = ProgressionEngine(calendar: Self.gregorian(Self.newYork))
        let monthly = goal(.quantity(unitLabel: "km"), 80, .monthly, start: at(2026, 10, 1, 8))
        let distance = [entry(monthly, 80, at(2026, 10, 15)), entry(monthly, 80, at(2026, 11, 28)), entry(monthly, 30, at(2026, 12, 1, 8))]
        let snapshot = engine.snapshot(for: monthly, entries: distance, asOf: at(2026, 12, 1, 9))
        #expect(snapshot.periodStart == at(2026, 12, 1, 0) && snapshot.periodEnd == at(2027, 1, 1, 0))
        #expect(snapshot.accumulatedValue == 30 && !snapshot.isComplete)
        #expect(snapshot.currentStreak == 2, "October and November were kept; December is still open")

        // Weekdays only. Kept Thursday and Friday, rested at the weekend, kept Monday.
        let weekdays = goal(start: at(2026, 11, 23, 8), schedule: GoalSchedule(weekdays: [2, 3, 4, 5, 6]))
        let kept = [at(2026, 11, 26), at(2026, 11, 27), at(2026, 11, 30)].map { engine.commitments.checkOff(for: weekdays, at: $0) }
        #expect(engine.snapshot(for: weekdays, entries: kept, asOf: at(2026, 11, 30, 20)).currentStreak == 3, "the weekend did not end it")
        #expect(engine.snapshot(for: weekdays, entries: kept, asOf: at(2026, 12, 1, 9)).currentStreak == 3, "nor has today, not yet done")
        // A scheduled day that was not kept does end it.
        let gap = [at(2026, 11, 24), at(2026, 11, 26), at(2026, 11, 27)].map { engine.commitments.checkOff(for: weekdays, at: $0) }
        #expect(engine.snapshot(for: weekdays, entries: gap, asOf: at(2026, 11, 27, 20)).currentStreak == 2)

        // A goal in another zone is counted on its own day.
        let tokyo = goal(.duration, 1800, start: at(2026, 11, 1), schedule: GoalSchedule(timeZoneIdentifier: "Asia/Tokyo"))
        let session = [entry(tokyo, 1800, at(2026, 12, 1, 9))] // 9am in New York is 11pm on the 1st in Tokyo.
        #expect(engine.snapshot(for: tokyo, entries: session, asOf: at(2026, 12, 1, 9, 30)).isComplete)
        #expect(!engine.snapshot(for: tokyo, entries: session, asOf: at(2026, 12, 1, 11)).isComplete, "Tokyo is on the 2nd by then")
    }
}
