import Foundation
import InItCore
import Testing

@Suite("Focus clock")
struct FocusClockTests {
    private let wall0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// A reading `seconds` after the start, with the steady clock agreeing with the wall clock.
    private func at(_ seconds: TimeInterval, mono base: TimeInterval = 5000, wallShift: TimeInterval = 0) -> ClockAnchor {
        ClockAnchor(wall: wall0.addingTimeInterval(seconds + wallShift), mono: base + seconds)
    }

    private func clock(_ plan: FocusPlan) -> FocusClock {
        FocusClock(plan: plan, startedAt: at(0))
    }

    // MARK: Plans

    @Test("a quick session is one block that ends")
    func quick() {
        let c = clock(.quick(minutes: 25))
        let mid = c.snapshot(at: at(600))
        #expect(mid.phase == .focus && mid.phaseRemaining == 900 && mid.focusedSeconds == 600 && !mid.isFinished)
        let end = c.snapshot(at: at(1500))
        #expect(end.isFinished && end.focusedSeconds == 1500)
        #expect(FocusPlan.quick(minutes: 25).totalSeconds == 1500)
    }

    @Test("pomodoro alternates focus and breaks and takes a long break after the fourth block")
    func pomodoro() {
        let plan = FocusPlan.pomodoro(focusMinutes: 25, breakMinutes: 5, longBreakMinutes: 15, cycles: 4)
        let c = clock(plan)
        #expect(c.snapshot(at: at(25 * 60 + 1)).phase == .shortBreak)
        #expect(c.snapshot(at: at(30 * 60 + 1)).phase == .focus)
        #expect(c.snapshot(at: at(30 * 60 + 1)).cycle == 2)
        // After block 4 the plan ends, with no break after the last block: 4 × 25 + 3 × 5 = 115 minutes.
        #expect(plan.totalSeconds == TimeInterval(115 * 60))
        #expect(c.snapshot(at: at(115 * 60)).isFinished)
        let longPlan = FocusPlan.pomodoro(focusMinutes: 25, breakMinutes: 5, longBreakMinutes: 15, cycles: 5)
        let c5 = clock(longPlan)
        // Three short breaks, then a long one before block 5.
        let beforeLong = TimeInterval((25 + 5) * 3 + 25) * 60
        #expect(c5.snapshot(at: at(beforeLong + 1)).phase == .longBreak)
    }

    @Test("breaks are not focus time")
    func breaksExcluded() {
        let c = clock(.pomodoro(focusMinutes: 25, breakMinutes: 5, cycles: 2))
        let snap = c.snapshot(at: at(27 * 60))
        #expect(snap.phase == .shortBreak)
        #expect(snap.focusedSeconds == 25 * 60)
        #expect(snap.breakSeconds == 2 * 60)
    }

    @Test("a stopwatch never ends and counts up")
    func stopwatch() {
        let c = clock(.stopwatch)
        let snap = c.snapshot(at: at(7200))
        #expect(snap.phase == .focus && snap.phaseRemaining == nil && !snap.isFinished && snap.focusedSeconds == 7200)
        #expect(FocusPlan.stopwatch.isOpenEnded)
    }

    @Test("an unlimited pomodoro keeps cycling")
    func unlimitedPomodoro() {
        let plan = FocusPlan.pomodoro(focusMinutes: 25, breakMinutes: 5, cycles: nil)
        #expect(plan.isOpenEnded && plan.totalSeconds == nil)
        #expect(!clock(plan).snapshot(at: at(10 * 3600)).isFinished)
    }

    @Test("custom intervals are bounded")
    func bounds() {
        let tiny = FocusPlan(kind: .quick, focusSeconds: 5)
        #expect(tiny.focusSeconds == FocusPlan.minimumFocusSeconds)
        let huge = FocusPlan(kind: .deep, focusSeconds: 99 * 3600, totalCycles: 99)
        #expect(huge.focusSeconds == FocusPlan.maximumFocusSeconds)
        #expect(huge.totalCycles == FocusPlan.maximumCycles)
    }

    // MARK: Pause, resume, skip

    @Test("pausing stops the clock and resuming continues from where it stopped")
    func pauseResume() {
        var c = clock(.quick(minutes: 25))
        c = c.pausing(at: at(300))
        #expect(!c.isRunning)
        #expect(c.snapshot(at: at(5000)).focusedSeconds == 300, "paused time is not focus time")
        c = c.resuming(at: at(5000))
        #expect(c.snapshot(at: at(5060)).focusedSeconds == 360)
    }

    @Test("skipping a break moves on without adding focus or break time")
    func skipBreak() {
        var c = clock(.pomodoro(focusMinutes: 25, breakMinutes: 5, cycles: 3))
        let inBreak = at(26 * 60)
        c = c.skippingBreak(at: inBreak)
        let snap = c.snapshot(at: inBreak)
        #expect(snap.phase == .focus && snap.cycle == 2)
        #expect(snap.focusedSeconds == 25 * 60)
        #expect(snap.breakSeconds == 60, "only the minute actually spent on break")
        #expect(c.skippingBreak(at: inBreak) == c, "nothing to skip during focus")
    }

    // MARK: Clocks that lie

    @Test("changing the device clock forward or back changes nothing")
    func wallClockChanges() {
        let c = clock(.quick(minutes: 25))
        let forward = at(300, wallShift: 3 * 3600)
        #expect(c.snapshot(at: forward).focusedSeconds == 300)
        #expect(c.clockWasAdjusted(now: forward))
        let back = at(300, wallShift: -3 * 3600)
        #expect(c.snapshot(at: back).focusedSeconds == 300)
        #expect(!c.clockWasAdjusted(now: at(300)))
    }

    @Test("after a restart the wall clock is used, and it never runs backwards")
    func restart() {
        let c = clock(.quick(minutes: 25))
        // The steady clock reset (device restarted): mono is far smaller than the anchor.
        let rebooted = ClockAnchor(wall: wall0.addingTimeInterval(600), mono: 12)
        #expect(c.snapshot(at: rebooted).focusedSeconds == 600)
        let earlier = ClockAnchor(wall: wall0.addingTimeInterval(-9000), mono: 3)
        #expect(c.snapshot(at: earlier).focusedSeconds == 0, "a clock set far back cannot give negative time")
    }

    @Test("a session left while the app was closed is finished when it is next read")
    func forceQuit() throws {
        let plan = FocusPlan.quick(minutes: 25)
        let started = FocusClock(plan: plan, startedAt: at(0))
        let data = try JSONEncoder().encode(started)
        let restored = try JSONDecoder().decode(FocusClock.self, from: data)
        let later = restored.snapshot(at: at(3 * 3600))
        #expect(later.isFinished)
        #expect(later.focusedSeconds == 1500, "credit stops at the planned end")
        #expect(restored == started)
    }

    @Test("the end time for a notification follows the steady clock")
    func plannedEnd() {
        let c = clock(.quick(minutes: 25))
        let now = at(300)
        #expect(c.plannedEnd(at: now) == now.wall.addingTimeInterval(1200))
        #expect(c.pausing(at: now).plannedEnd(at: now) == nil, "no end while paused")
        let b = clock(.pomodoro(focusMinutes: 25, breakMinutes: 5, cycles: 2))
        #expect(b.nextPhaseChange(at: at(60)) == at(60).wall.addingTimeInterval(24 * 60))
    }

    @Test("someone joining a running room follows its phases and is only credited from when they arrived")
    func joinOffset() throws {
        let plan = FocusPlan.pomodoro(focusMinutes: 25, breakMinutes: 5, cycles: 3)
        // They arrive 20 minutes into the room's first focus block.
        let c = FocusClock(plan: plan, startedAt: at(0), joinOffset: 20 * 60)
        let first = c.snapshot(at: at(0))
        #expect(first.phase == .focus && first.phaseRemaining == 5 * 60 && first.focusedSeconds == 0)
        let later = c.snapshot(at: at(7 * 60))
        #expect(later.phase == .shortBreak, "the room's break started two minutes ago")
        #expect(later.focusedSeconds == 5 * 60, "only the five minutes they were there")
        #expect(try c.secondsUntilEnd(at: at(0)) == #require(plan.totalSeconds) - 20 * 60)
    }

    @Test("a forgotten timer is capped")
    func cap() {
        let c = clock(.stopwatch)
        #expect(c.activeSeconds(at: at(30 * 3600)) == FocusClock.maximumActiveSeconds)
    }
}

@Suite("Focus stats")
struct FocusStatsTests {
    private let me = UserID()
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        c.firstWeekday = 2
        return c
    }

    /// A Wednesday.
    private let now = Date(timeIntervalSince1970: 1_800_000_000 + 12 * 3600)

    private func record(
        daysAgo: Int,
        hour: Int = 9,
        minutes: Int,
        kind: FocusPlan.Kind = .quick,
        goal: GoalID? = nil,
        env: FocusEnvironment = .cozyStudy,
        with others: [UserID] = [],
        together: Int = 0
    ) -> FocusSessionRecord {
        let day = calendar.startOfDay(for: now).addingTimeInterval(-TimeInterval(daysAgo) * 86_400 + TimeInterval(hour * 3600))
        return FocusSessionRecord(
            ownerID: me, kind: kind, startedAt: day, endedAt: day.addingTimeInterval(TimeInterval(minutes * 60)),
            focusedSeconds: TimeInterval(minutes * 60), goalID: goal, environment: env, companions: others,
            togetherSeconds: TimeInterval(together * 60)
        )
    }

    @Test("today, week and month add up, and sessions under a minute are ignored")
    func totals() {
        let tiny = FocusSessionRecord(ownerID: me, kind: .quick, startedAt: now, endedAt: now, focusedSeconds: 30)
        let stats = FocusStatsBuilder.stats(
            from: [record(daysAgo: 0, minutes: 50), record(daysAgo: 0, hour: 14, minutes: 25), record(daysAgo: 1, minutes: 30), tiny],
            now: now, calendar: calendar
        )
        #expect(stats.todaySeconds == 75 * 60)
        #expect(stats.weekSeconds >= 75 * 60)
        #expect(stats.sessionCount == 3)
        #expect(stats.longestSeconds == 50 * 60)
        #expect(stats.lastSevenDays.count == 7 && stats.lastSevenDays.last == 75 * 60)
        #expect(stats.focusDaysThisWeek == 2)
    }

    @Test("shared and personal time are kept apart, partners are ranked by sessions together")
    func sharedTime() {
        let a = UserID(), b = UserID()
        let stats = FocusStatsBuilder.stats(from: [
            record(daysAgo: 0, minutes: 60, with: [a, b], together: 40),
            record(daysAgo: 1, minutes: 30, with: [a], together: 30),
            record(daysAgo: 2, minutes: 20),
        ], now: now, calendar: calendar)
        #expect(stats.sharedSeconds == 70 * 60)
        #expect(stats.personalSeconds == 40 * 60)
        #expect(stats.partners.first?.userID == a)
        #expect(stats.partners.first?.sessions == 2)
    }

    @Test("a usual start hour only appears with enough history, and favourites are the most used")
    func habits() {
        let g1 = GoalID(), g2 = GoalID()
        #expect(FocusStatsBuilder.stats(from: [record(daysAgo: 0, minutes: 30)], now: now, calendar: calendar).usualStartHour == nil)
        let stats = FocusStatsBuilder.stats(from: [
            record(daysAgo: 0, hour: 22, minutes: 30, goal: g1, env: .rainyWindow),
            record(daysAgo: 1, hour: 22, minutes: 40, goal: g1, env: .rainyWindow),
            record(daysAgo: 2, hour: 9, minutes: 20, goal: g2, env: .cozyStudy),
        ], now: now, calendar: calendar)
        #expect(stats.usualStartHour == 22)
        #expect(stats.favouriteGoal == g1)
        #expect(stats.favouriteEnvironment == .rainyWindow)
    }

    @Test("the same session saved twice is one record")
    func idempotentRecord() async {
        let store = InMemoryFocusHistory()
        let r = record(daysAgo: 0, minutes: 30)
        await store.save(r)
        await store.save(r)
        #expect(await store.records(for: me).count == 1)
        #expect(record(daysAgo: 0, minutes: 30).id == r.id)
    }

    @Test("durations read naturally")
    func durations() {
        #expect(FocusStatsBuilder.duration(75 * 60) == "1h 15m")
        #expect(FocusStatsBuilder.duration(2 * 3600) == "2h")
        #expect(FocusStatsBuilder.duration(45 * 60) == "45m")
        #expect(FocusStatsBuilder.duration(20) == "20s")
    }
}
