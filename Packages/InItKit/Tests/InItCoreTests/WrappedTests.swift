import Foundation
import InItCore
import Testing

@Suite("Wrapped: periods, report, circle report, sharing")
struct WrappedTests {
    private static let newYork = TimeZone(identifier: "America/New_York")!
    private static let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    private static func gregorian(_ zone: TimeZone, firstWeekday: Int = 1) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private let calendar = gregorian(newYork)
    private let me = UserID()

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, zone: TimeZone = newYork) -> Date {
        Self.gregorian(zone).date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private var builder: WrappedBuilder {
        WrappedBuilder(engine: ProgressionEngine(calendar: calendar))
    }

    /// The week of Sunday 29 November to Saturday 5 December 2026.
    private var week: WrappedPeriod {
        WrappedPeriod.containing(at(2026, 12, 2), kind: .week, calendar: calendar)!
    }

    private var reportNow: Date {
        at(2026, 12, 6, 10)
    }

    private func daily(_ title: String = "Read", weekdays: Set<Int> = [], source: TrackingSourceID? = nil) -> Goal {
        Goal(
            ownerID: me, title: title, category: .fitness,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily),
            tracking: source == nil ? .manual : .automaticWhenAuthorized, trackingSource: source,
            createdAt: at(2026, 11, 1, 8), schedule: GoalSchedule(weekdays: weekdays)
        )
    }

    private func done(_ goal: Goal, on days: [Int], month: Int = 12) -> [ProgressEntry] {
        days.map { ProgressEntry(goalID: goal.id, value: 1, recordedAt: at(2026, month, $0)) }
    }

    private func report(_ input: WrappedInput, period: WrappedPeriod? = nil) -> WrappedReport {
        builder.report(for: period ?? week, input: input, now: reportNow)
    }

    // MARK: Periods

    @Test("Week, month and year boundaries come from the calendar and are half-open")
    func boundaries() throws {
        let sunday = try #require(WrappedPeriod.containing(at(2026, 12, 2), kind: .week, calendar: calendar))
        #expect(sunday.interval.start == at(2026, 11, 29, 0) && sunday.interval.end == at(2026, 12, 6, 0))
        #expect(sunday.contains(at(2026, 11, 29, 0)) && !sunday.contains(at(2026, 12, 6, 0)))
        // The same instant in a Monday-first calendar belongs to a different week.
        let monday = try #require(WrappedPeriod.containing(
            at(2026, 11, 29, 12),
            kind: .week,
            calendar: Self.gregorian(Self.newYork, firstWeekday: 2)
        ))
        #expect(monday.interval.start == at(2026, 11, 23, 0))
        let month = try #require(WrappedPeriod.containing(at(2026, 2, 14), kind: .month, calendar: calendar))
        #expect(month.interval.start == at(2026, 2, 1, 0) && month.interval.end == at(2026, 3, 1, 0))
        let year = try #require(WrappedPeriod.containing(at(2026, 6, 1), kind: .year, calendar: calendar))
        #expect(year.interval.start == at(2026, 1, 1, 0) && year.interval.end == at(2027, 1, 1, 0))
    }

    @Test("A daylight-saving week is 167 or 169 hours long and still starts and ends at midnight")
    func daylightSaving() throws {
        // US clocks went forward on Sunday 8 March 2026 and back on Sunday 1 November 2026.
        let spring = try #require(WrappedPeriod.containing(at(2026, 3, 10), kind: .week, calendar: calendar))
        #expect(spring.interval.duration == 167 * 3600)
        #expect(spring.interval.start == at(2026, 3, 8, 0) && spring.interval.end == at(2026, 3, 15, 0))
        let autumn = try #require(WrappedPeriod.containing(at(2026, 11, 3), kind: .week, calendar: calendar))
        #expect(autumn.interval.duration == 169 * 3600)
        let previous = try #require(WrappedPeriod.relative(-1, kind: .week, to: at(2026, 3, 10), calendar: calendar))
        #expect(previous.interval.end == spring.interval.start, "neighbouring weeks meet exactly across the change")
    }

    @Test("Changing time zone moves the boundary with the person's calendar, never the data")
    func timeZoneChange() throws {
        let instant = at(2026, 12, 5, 22) // Saturday night in New York, already Sunday in Tokyo.
        let home = try #require(WrappedPeriod.containing(instant, kind: .week, calendar: calendar))
        let away = try #require(WrappedPeriod.containing(instant, kind: .week, calendar: Self.gregorian(Self.tokyo)))
        #expect(home.interval.start == at(2026, 11, 29, 0))
        #expect(away.interval.start == at(2026, 12, 6, 0, zone: Self.tokyo))
        #expect(home != away)
        #expect(home.label(calendar: calendar) == "Nov 29 – Dec 5")
    }

    @Test("Relative periods step by calendar units, including across a year")
    func relative() throws {
        let lastMonth = try #require(WrappedPeriod.relative(-1, kind: .month, to: at(2026, 1, 20), calendar: calendar))
        #expect(lastMonth.interval.start == at(2025, 12, 1, 0))
        #expect(lastMonth.label(calendar: calendar) == "December 2025")
        #expect(WrappedPeriodKind.week.phrase(offset: -1) == "last week")
    }

    // MARK: Report

    @Test("Commitments met, consistency and the longest run are counted for the period only")
    func counts() {
        let goal = daily()
        // Kept Sunday 29 Nov through Tuesday 1 Dec, skipped Wed, kept Thu and Fri. Saturday not logged yet.
        let entries = done(goal, on: [1, 3, 4, 2], month: 12) + done(goal, on: [29, 30], month: 11)
        let input = WrappedInput(goals: [goal], entries: [goal.id: entries])
        let result = report(input)
        #expect(result.stat("commitments.completed")?.value == "6")
        #expect(result.stat("consistency.rate")?.value == "6 of 7")
        #expect(result.stat("consistency.longestRun")?.value == "6")
        #expect(result.stat("consistency.activeDays")?.value == "6")
        #expect(!result.isQuiet)
        // Entries from outside the week add nothing.
        let outside = report(WrappedInput(goals: [goal], entries: [goal.id: done(goal, on: [10, 11, 12], month: 11)]))
        #expect(outside.stat("commitments.completed") == nil)
    }

    @Test("Rest days are neutral: they do not count as planned days and they do not end a run")
    func restDaysAreNeutral() throws {
        // Weekdays only (Calendar numbering: 2 Monday ... 6 Friday). Sunday and Saturday are rest days.
        let goal = daily(weekdays: [2, 3, 4, 5, 6])
        let input = WrappedInput(goals: [goal], entries: [goal.id: done(goal, on: [30], month: 11) + done(goal, on: [1, 2, 3, 4])])
        let result = try report(input, period: #require(WrappedPeriod.containing(at(2026, 12, 2), kind: .week, calendar: calendar)))
        #expect(result.stat("consistency.rate")?.value == "5 of 5", "Sunday and Saturday are rest days, not shortfalls")
        // A run that spans a weekend keeps going.
        let spanning = daily(weekdays: [2, 3, 4, 5, 6])
        let fortnight = WrappedPeriod(kind: .month, interval: DateInterval(start: at(2026, 11, 1, 0), end: at(2026, 12, 1, 0)))
        let friday = done(spanning, on: [6, 9], month: 11) // Friday 6th, Monday 9th
        let spanned = builder.report(for: fortnight, input: WrappedInput(goals: [spanning], entries: [spanning.id: friday]), now: reportNow)
        #expect(spanned.stat("consistency.longestRun")?.value == "2", "Friday then Monday is two in a row across the weekend")
    }

    @Test("A sparse or empty period is a warm quiet report with no zeros")
    func quiet() {
        let empty = report(WrappedInput())
        #expect(empty.isQuiet && empty.stats.isEmpty)
        #expect(empty.headline == "A quiet week.")
        let goal = daily()
        let sparse = report(WrappedInput(goals: [goal], entries: [goal.id: []]))
        #expect(sparse.isQuiet)
        for stat in empty.stats + sparse.stats {
            #expect(stat.value != "0")
        }
        // One real thing is not quiet.
        let one = report(WrappedInput(goals: [goal], entries: [goal.id: done(goal, on: [2])]))
        #expect(!one.isQuiet && one.stat("commitments.completed")?.value == "1")
    }

    @Test("Focus time, challenges, milestones and Milo's rewards come from the ledger and rewards")
    func ledgerStats() {
        let day = DayKey(at(2026, 12, 2), calendar: calendar)
        let goal = daily()
        let events = [
            AchievementEvent.focusSessionCompleted(sessionID: "a", minutes: 25, at: at(2026, 12, 2), dayKey: day),
            AchievementEvent.focusSessionCompleted(sessionID: "b", minutes: 50, at: at(2026, 12, 3), dayKey: day),
            AchievementEvent.focusSessionCompleted(sessionID: "old", minutes: 90, at: at(2026, 11, 20), dayKey: day),
            AchievementEvent.challengeJoined(challengeID: "c1", at: at(2026, 12, 1)),
            AchievementEvent.challengeCompleted(challengeID: "c2", collective: true, at: at(2026, 12, 4)),
            AchievementEvent.consistencyMilestone(goalID: goal.id, streakDays: 7, at: at(2026, 12, 4), dayKey: day),
            AchievementEvent.miloMilestone(.costumesOwned, value: 2, at: at(2026, 12, 4)),
        ]
        let outfit = CostumeEntitlement(track: CostumeTrackID(rawValue: "fitness"), outfitID: "headband", earnedAt: at(2026, 12, 3))
        let input = WrappedInput(goals: [goal], events: events, outfitsEarned: [outfit])
        let result = report(input)
        #expect(result.stat("focus.time")?.value == "1h 15m")
        #expect(result.stat("challenges.completed")?.value == "1" && result.stat("challenges.joined")?.value == "1")
        #expect(result.stat("milestones.reached")?.detail == "including a 7-day run")
        #expect(result.stat("milo.outfits")?.value == "1" && result.stat("milo.growth")?.value == "1")
    }

    @Test("Achievements unlocked are listed by rarity with their artwork; private ones start off")
    func achievements() throws {
        let unlocks = [
            AchievementUnlock(achievementID: .firstGoal, unlockedAt: at(2026, 12, 2), definitionVersion: 1, visibility: .friends),
            AchievementUnlock(achievementID: .sevenDays, unlockedAt: at(2026, 12, 3), definitionVersion: 1, visibility: .privateOnly),
            AchievementUnlock(achievementID: .firstCircle, unlockedAt: at(2026, 10, 3), definitionVersion: 1, visibility: .friends),
        ]
        let result = report(WrappedInput(unlocks: unlocks))
        let open = try #require(result.stat("achievements.unlocked"))
        #expect(open.value == "1" && open.items.first?.artworkID != nil && open.defaultIncluded)
        let hidden = try #require(result.stat("achievements.private"))
        #expect(hidden.value == "1" && !hidden.defaultIncluded && hidden.sensitivity == .personal)
    }

    @Test("Comebacks after a pause are counted and framed warmly")
    func comebacks() throws {
        let goal = daily()
        // Kept Sunday and Monday, paused Tuesday through Thursday, back on Friday.
        let input = WrappedInput(goals: [goal], entries: [goal.id: done(goal, on: [29, 30], month: 11) + done(goal, on: [4])])
        let result = report(input)
        let stat = try #require(result.stat("comebacks.count"))
        #expect(stat.value == "1" && stat.detail?.contains("That's the hard part") == true)
    }

    @Test("Most consistent commitments name commitments, so they start off and are personal")
    func topCommitments() throws {
        let read = daily("Read"), run = daily("Run")
        let input = WrappedInput(goals: [read, run], entries: [read.id: done(read, on: [1, 2, 3]), run.id: done(run, on: [1])])
        let top = try #require(report(input).stat("commitments.top"))
        #expect(top.namesCommitments && !top.defaultIncluded && top.sensitivity == .personal)
        #expect(top.items.first?.title.hasPrefix("Read") == true)
    }

    // MARK: Sensitivity

    @Test("Health-derived stats exist, are classed healthDerived and are off by default")
    func healthDefaultsOff() {
        let day = DayKey(at(2026, 12, 2), calendar: calendar)
        let events = [
            AchievementEvent.healthDayTotal(.steps, dayKey: day, value: 8000, at: at(2026, 12, 2)),
            AchievementEvent.workoutCompleted(dayKey: day, verified: true, at: at(2026, 12, 2)),
        ]
        let result = report(WrappedInput(events: events, mealsLogged: [at(2026, 12, 2)], averageSleepHours: 7.4, weightChangeKg: -0.4))
        let health = result.stats.filter { $0.category == .health }
        #expect(Set(health.map(\.id)) == ["health.steps", "health.workouts", "health.sleep", "health.meals", "health.weight"])
        let bodyAndSleep: Set<String> = ["health.sleep", "health.meals", "health.weight"]
        #expect(health.filter { !bodyAndSleep.contains($0.id) }.allSatisfy { $0.sensitivity == .healthDerived && !$0.defaultIncluded })
        // Sleep is a personal-only source; weight and nutrition stay on the device: none can be shared at all.
        #expect(health.filter { bodyAndSleep.contains($0.id) }.allSatisfy { $0.sensitivity == .privateOnly && !$0.sensitivity.isShareable })
        var forcedOn = ShareSelection(stats: result.stats)
        for id in bodyAndSleep {
            forcedOn.set(id, included: true)
        }
        #expect(forcedOn.included(from: result.stats).allSatisfy { !bodyAndSleep.contains($0.id) })
        let selection = ShareSelection(stats: result.stats)
        #expect(health.allSatisfy { !selection.isIncluded($0.id) })
        // Even a preference set with health listed does not turn them on.
        var preferences = WrappedPreferences.standard
        preferences.enabledCategories.insert(.health)
        #expect(health.allSatisfy { !ShareSelection(stats: result.stats, preferences: preferences).isIncluded($0.id) })
    }

    @Test("Commitments fed by Health or a personal-only source never add into a shareable stat")
    func sourcesAreKeptApart() throws {
        let sleep = daily("Sleep", source: .healthSleep) // personalOnly
        let steps = daily("Steps", source: .healthSteps) // Health-fed, competitive-eligible
        let plain = daily("Read")
        let input = WrappedInput(
            goals: [sleep, steps, plain],
            entries: [sleep.id: done(sleep, on: [1, 2, 3]), steps.id: done(steps, on: [1, 2]), plain.id: done(plain, on: [1])]
        )
        let result = report(input)
        #expect(result.stat("commitments.completed")?.value == "1", "only the hand-entered commitment")
        #expect(result.stat("commitments.completed.health")?.value == "2")
        let priv = try #require(result.stat("commitments.completed.private"))
        #expect(priv.value == "3" && priv.sensitivity == .privateOnly)
        #expect(result.stat("commitments.top")?.items.count == 1)
    }

    @Test("A personal-only stat can never be included in a share, whatever is asked")
    func personalOnlyImpossible() {
        let sleep = daily("Sleep", source: .healthSleep)
        let result = report(WrappedInput(goals: [sleep], entries: [sleep.id: done(sleep, on: [1, 2])]))
        let ids = result.stats.filter { $0.sensitivity == .privateOnly }.map(\.id)
        #expect(!ids.isEmpty)
        var selection = ShareSelection(stats: result.stats)
        for id in ids {
            #expect(!selection.canToggle(id))
            selection.set(id, included: true)
            #expect(!selection.isIncluded(id))
        }
        #expect(selection.included(from: result.stats).allSatisfy { $0.sensitivity != .privateOnly })
        // The stat type itself cannot be made default-on.
        let forced = WrappedStat(
            id: "x",
            category: .health,
            sensitivity: .privateOnly,
            defaultIncluded: true,
            value: "1",
            label: "x",
            symbolName: "lock"
        )
        #expect(!forced.defaultIncluded)
        #expect(!ShareSelection(stats: [forced]).isIncluded("x"))
    }

    // MARK: Share selection

    @Test("Share defaults: public stats on, names off, health off; preferences lift names and trim categories")
    func shareDefaults() {
        let read = daily("Read")
        let input = WrappedInput(goals: [read], entries: [read.id: done(read, on: [1, 2, 3])])
        let result = report(input)
        let selection = ShareSelection(stats: result.stats)
        #expect(selection.isIncluded("commitments.completed"))
        #expect(!selection.isIncluded("commitments.top"))
        var preferences = WrappedPreferences.standard
        preferences.includesCommitmentNames = true
        preferences.enabledCategories.remove(.consistency)
        let custom = ShareSelection(stats: result.stats, preferences: preferences)
        #expect(custom.isIncluded("commitments.top"))
        #expect(!custom.isIncluded("consistency.rate"))
        var toggled = selection
        toggled.set("commitments.completed", included: false)
        #expect(!toggled.included(from: result.stats).contains { $0.id == "commitments.completed" })
        #expect(WrappedPreferences.standard.weeklyReadyNotification == false && WrappedPreferences.standard
            .monthlyReadyNotification == false)
    }

    @Test("The share gate allows no export until the preview has been shown")
    func gate() {
        var gate = ShareGate()
        #expect(!gate.canExport)
        gate.markPreviewShown()
        #expect(gate.canExport)
        gate.reset()
        #expect(!gate.canExport)
    }

    @Test("Preferences survive an encode and decode, and older data decodes to safe defaults")
    func preferencesCoding() throws {
        var preferences = WrappedPreferences.standard
        preferences.weeklyReadyNotification = true
        preferences.enabledCategories.remove(.milo)
        let data = try JSONEncoder().encode(preferences)
        #expect(try JSONDecoder().decode(WrappedPreferences.self, from: data) == preferences)
        let old = try JSONDecoder().decode(WrappedPreferences.self, from: Data("{}".utf8))
        #expect(old == .standard && !old.enabledCategories.contains(.health) && !old.includesCommitmentNames)
    }

    @Test("Ready notifications are planned only when switched on, at the start of the week or month")
    func readyPlanner() {
        #expect(WrappedReadyPlanner.requests(for: .standard, calendar: calendar).isEmpty)
        var preferences = WrappedPreferences.standard
        preferences.weeklyReadyNotification = true
        preferences.monthlyReadyNotification = true
        let requests = WrappedReadyPlanner.requests(for: preferences, calendar: calendar)
        #expect(requests.count == 2)
        #expect(requests.first { $0.kind == .week }?.components.weekday == calendar.firstWeekday)
        #expect(requests.first { $0.kind == .month }?.components.day == 1)
        #expect(requests.allSatisfy { $0.title.hasSuffix("is ready") })
    }

    // MARK: Tone

    @Test("No Wrapped copy contains shaming or guilt language, busy or quiet")
    func tone() throws {
        let goal = daily(weekdays: [2, 4])
        let busy = WrappedInput(
            goals: [goal], entries: [goal.id: done(goal, on: [30, 1])],
            unlocks: [AchievementUnlock(achievementID: .firstGoal, unlockedAt: at(2026, 12, 2), definitionVersion: 1, visibility: .friends)]
        )
        var text: [String] = []
        for kind in WrappedPeriodKind.allCases {
            for input in [busy, WrappedInput()] {
                let period = try #require(WrappedPeriod.containing(at(2026, 12, 2), kind: kind, calendar: calendar))
                text += WrappedCopy.allText(of: builder.report(for: period, input: input, now: reportNow))
            }
        }
        let circle = CircleWrappedBuilder.report(
            for: week,
            input: CircleWrappedInput(circleName: "Pod", members: []),
            calendar: calendar,
            now: reportNow
        )
        text += circle.allText
        for line in text {
            let lowered = line.lowercased()
            for word in WrappedCopy.bannedWords {
                #expect(!lowered.contains(word), "\"\(line)\" contains \"\(word)\"")
            }
        }
    }

    // MARK: Circle

    private func member(
        _ completions: Int, focus: Int = 0, hidden: Bool = false, deleted: Bool = false, shares: Bool = true, hidesName: Bool = false
    ) -> CircleWrappedMember {
        CircleWrappedMember(
            userID: UserID(), isHidden: hidden, isDeleted: deleted, sharesWithCircle: shares, hidesName: hidesName,
            completions: completions, focusMinutes: focus
        )
    }

    @Test("A circle report is collective: blocked, deleted and non-sharing members add nothing")
    func circleExclusions() {
        let members = [
            member(5, focus: 30), member(7, focus: 60), member(4, focus: 30), member(11), member(3),
            member(0, focus: 500), // counts as a member but did nothing countable: not "showed up", adds nothing
            member(100, focus: 999, hidden: true), member(200, deleted: true), member(300, shares: false),
        ]
        let report = CircleWrappedBuilder.report(
            for: week,
            input: CircleWrappedInput(circleName: "Pod", members: members),
            calendar: calendar,
            now: reportNow
        )
        #expect(report.stat("circle.completions")?.value == "30")
        #expect(report.stat("circle.focus")?.value == "2h")
        #expect(report.stat("circle.contributors")?.value == "5")
        #expect(report.contributors == 5)
    }

    @Test("A member who hides their name still counts, and nothing in the report identifies anyone")
    func circleAnonymity() {
        let named = member(5), anonymous = member(9, hidesName: true), third = member(2)
        let report = CircleWrappedBuilder.report(
            for: week,
            input: CircleWrappedInput(circleName: "Pod", members: [named, anonymous, third, member(1), member(1)]),
            calendar: calendar, now: reportNow
        )
        #expect(report.stat("circle.completions")?.value == "18")
        let dump = String(describing: report)
        for id in [named.userID, anonymous.userID, third.userID] {
            #expect(!dump.contains(id.description))
        }
        // No individual's number stands alone as a stat.
        #expect(!report.stats.contains { $0.id != "circle.contributors" && ($0.value == "9" || $0.value == "5") })
    }

    @Test("With fewer than five contributors the totals that could point at one person are withheld")
    func circleMinimum() throws {
        let small = CircleWrappedBuilder.report(
            for: week, input: CircleWrappedInput(circleName: "Two", members: [member(5), member(6)]), calendar: calendar, now: reportNow
        )
        #expect(small.stat("circle.completions") == nil && small.contributors == nil && small.isQuiet)
        // Circle-level things (a finished group commitment) still count.
        let commitment = try GroupCommitment(
            circleID: CircleID(), creatorID: me, title: "Walk", mode: .together, metric: CommitmentMetric(category: .fitness),
            sharedTarget: 10, startDay: LocalDay(year: 2026, month: 11, day: 20), endDay: LocalDay(year: 2026, month: 12, day: 3),
            completedAt: at(2026, 12, 3)
        )
        let withCommitment = CircleWrappedBuilder.report(
            for: week, input: CircleWrappedInput(circleName: "Two", members: [member(5), member(6)], groupCommitments: [commitment]),
            calendar: calendar, now: reportNow
        )
        #expect(withCommitment.stat("circle.groupCommitments")?.value == "1" && !withCommitment.isQuiet)
    }

    @Test("Four members who showed up are still too few; five are enough")
    func circleFiveMinimum() {
        let four = CircleWrappedBuilder.report(
            for: week, input: CircleWrappedInput(circleName: "Four", members: (1 ... 4).map { member($0) } + [member(0), member(0)]),
            calendar: calendar, now: reportNow
        )
        #expect(
            four.stat("circle.completions") == nil && four.contributors == nil,
            "members with nothing countable don't make up the number"
        )
        let five = CircleWrappedBuilder.report(
            for: week, input: CircleWrappedInput(circleName: "Five", members: (1 ... 5).map { member($0) }), calendar: calendar,
            now: reportNow
        )
        #expect(five.contributors == 5)
    }

    @Test("Circle activity from members who do not count is not counted")
    func circleActivityFiltering() {
        let circleID = CircleID()
        let visible = member(1), blocked = member(1, hidden: true)
        let members = [visible, member(1), member(1), member(1), member(1), blocked]
        let events = [
            CircleActivityEvent(
                circleID: circleID,
                kind: .achievementUnlocked,
                actorID: visible.userID,
                idempotencyKey: "a",
                occurredAt: at(2026, 12, 2)
            ),
            CircleActivityEvent(
                circleID: circleID,
                kind: .achievementUnlocked,
                actorID: blocked.userID,
                idempotencyKey: "b",
                occurredAt: at(2026, 12, 2)
            ),
            CircleActivityEvent(
                circleID: circleID,
                kind: .achievementUnlocked,
                actorID: UserID(),
                idempotencyKey: "c",
                occurredAt: at(2026, 12, 2)
            ),
            CircleActivityEvent(
                circleID: circleID,
                kind: .challengeCompleted,
                actorID: nil,
                idempotencyKey: "d",
                occurredAt: at(2026, 12, 2)
            ),
            CircleActivityEvent(
                circleID: circleID,
                kind: .challengeCompleted,
                actorID: nil,
                idempotencyKey: "e",
                occurredAt: at(2026, 11, 2)
            ),
        ]
        let report = CircleWrappedBuilder.report(
            for: week, input: CircleWrappedInput(circleName: "Pod", members: members, activity: events), calendar: calendar, now: reportNow
        )
        #expect(report.stat("circle.achievements")?.value == "1", "only the visible member's unlock")
        #expect(report.stat("circle.challenges")?.value == "1", "only the one inside the week")
    }
}
