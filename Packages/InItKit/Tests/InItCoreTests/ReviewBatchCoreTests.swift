import Foundation
import InItCore
import Testing

/// Review batch 1: health day dating, focus-session parity, ledger evaluation skipping.
@Suite("Review batch 1: core")
struct ReviewBatchCoreTests {
    private static let zone = TimeZone(identifier: "America/New_York")!
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        Self.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func steps(day: Date, value: Double = 8000) -> TrackingEvent {
        let start = Self.calendar.startOfDay(for: day)
        let end = Self.calendar.date(byAdding: .day, value: 1, to: start)!
        return TrackingEvent(
            sourceID: .healthSteps, dedupKey: "day-\(DayKey(start, calendar: Self.calendar).rawValue)", measurement: value,
            unit: .steps, timestamp: start, periodStart: start, periodEnd: end, evidence: .deviceCorroborated
        )
    }

    @Test("Health day totals are dated within their own day, never the next midnight or the future")
    func healthDayDating() {
        let now = date(2026, 12, 1, 9)
        let events = AchievementBackfill.trackingEvents(
            from: [steps(day: date(2026, 12, 1, 3)), steps(day: date(2026, 11, 29, 3))], calendar: Self.calendar, now: now
        )
        #expect(events.count == 2)
        #expect(events.allSatisfy { $0.occurredAt <= now }, "today's partial total is not in the future")
        for event in events {
            guard case let .healthDayTotal(_, key, _) = event.payload else { continue }
            #expect(DayKey(event.occurredAt, calendar: Self.calendar).rawValue == key)
        }
    }

    @Test("Wrapped keeps the last day of a week and of a year in its own period")
    func wrappedBoundaries() throws {
        let builder = WrappedBuilder(engine: ProgressionEngine(calendar: Self.calendar))
        // Old ledgers dated these at the next midnight.
        func legacy(_ day: Date) -> AchievementEvent {
            let e = steps(day: day)
            return .healthDayTotal(.steps, dayKey: DayKey(e.periodStart, calendar: Self.calendar), value: 5000, at: e.periodEnd)
        }
        let saturday = legacy(date(2026, 12, 5, 12))
        let dec31 = legacy(date(2026, 12, 31, 12))
        let now = date(2027, 1, 10)
        let week = try #require(WrappedPeriod.containing(date(2026, 12, 2), kind: .week, calendar: Self.calendar))
        let nextWeek = try #require(WrappedPeriod.containing(date(2026, 12, 8), kind: .week, calendar: Self.calendar))
        let input = WrappedInput(events: [saturday, dec31])
        #expect(builder.report(for: week, input: input, now: now).stats.contains { $0.id == "health.steps" })
        #expect(!builder.report(for: nextWeek, input: input, now: now).stats.contains { $0.id == "health.steps" })
        let year = try #require(WrappedPeriod.containing(date(2026, 6, 1), kind: .year, calendar: Self.calendar))
        let nextYear = try #require(WrappedPeriod.containing(date(2027, 6, 1), kind: .year, calendar: Self.calendar))
        let yearInput = WrappedInput(events: [dec31])
        #expect(builder.report(for: year, input: yearInput, now: now).stats.contains { $0.id == "health.steps" })
        #expect(!builder.report(for: nextYear, input: yearInput, now: now).stats.contains { $0.id == "health.steps" })
    }

    @Test("Backfill counts a timer entry as a focus session only from one minute, like the live path")
    func focusParity() {
        let goal = Goal(
            ownerID: UserID(), title: "Study", category: .reading,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: date(2026, 11, 1)
        )
        let short = ProgressEntry(goalID: goal.id, value: 30, recordedAt: date(2026, 11, 2, 9), source: .timer)
        let long = ProgressEntry(goalID: goal.id, value: 600, recordedAt: date(2026, 11, 2, 10), source: .timer)
        let events = AchievementBackfill.events(
            goals: [goal], entries: [goal.id: [short, long]], calendar: Self.calendar, now: date(2026, 11, 3)
        )
        let focus = events.filter {
            if case .focusSessionCompleted = $0.payload {
                true
            } else {
                false
            }
        }
        #expect(focus.count == 1)
    }

    @Test("apply skips evaluation when nothing changed, and reports only newly added events")
    func applySkipsAndReports() {
        let definitions = AchievementCatalog.definitions
        let now = date(2026, 12, 1)
        var ledger = AchievementLedger()
        let event = AchievementEvent.circleCreated(circleID: CircleID(), at: now)
        let first = ledger.applyReporting([event], definitions: definitions, now: now)
        #expect(first.changed && first.addedEventKeys == [event.idempotencyKey])
        let second = ledger.applyReporting([event], definitions: definitions, now: now)
        #expect(!second.changed && second.addedEventKeys.isEmpty && second.unlocks.isEmpty)
        let before = ledger
        _ = ledger.applyReporting([event], definitions: definitions, now: now)
        #expect(ledger == before)
        // A changed catalog is evaluated again.
        let third = ledger.applyReporting([event], definitions: Array(definitions.dropLast()), now: now)
        #expect(third.changed)
    }
}
