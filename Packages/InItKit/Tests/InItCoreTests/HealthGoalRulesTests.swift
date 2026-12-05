import Foundation
import InItCore
import Testing

/// Phase 2 rules that need no app: what a goal's own words describe, what existing activity counts
/// for a new goal, and that editing a target never completes earlier periods.
@Suite("Stabilization: Apple Health goal rules")
struct HealthGoalRulesTests {
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private let engine = ProgressionEngine(calendar: Self.utc)
    private let me = UserID()

    /// Monday 30 November 2026, 00:00 UTC, plus `day` days and `hour` hours.
    private func at(_ day: Int, _ hour: Double = 12) -> Date {
        Date(timeIntervalSince1970: 1_795_996_800).addingTimeInterval(Double(day) * 86_400 + hour * 3600)
    }

    private func steps(_ day: Int, _ amount: Double) -> TrackingEvent {
        let start = at(day, 0)
        return TrackingEvent(
            sourceID: .healthSteps, dedupKey: TrackingEvent.dayDedupKey(dayStart: start, calendar: Self.utc), measurement: amount,
            unit: .steps, timestamp: start.addingTimeInterval(12 * 3600), periodStart: start, periodEnd: start.addingTimeInterval(86_400),
            evidence: .deviceCorroborated
        )
    }

    private func stepGoal(createdAt: Date, target: Double = 10_000) -> Goal {
        Goal(
            ownerID: me, title: "Walk 10,000 steps every day", category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "steps"), value: target, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthSteps, createdAt: createdAt
        )
    }

    // MARK: What the words say

    @Test("A goal's own words describe its target", arguments: [
        ("Walk 10,000 steps every day", GoalMetric.quantity(unitLabel: "steps"), 10_000.0, GoalCadence.daily),
        ("10k steps", .quantity(unitLabel: "steps"), 10_000, .daily),
        ("Gym 3 times a week", .count(unitLabel: "sessions"), 3, .weekly),
        ("Read 20 pages", .count(unitLabel: "pages"), 20, .daily),
        ("Meditate 1 hour a day", .duration, 60, .daily),
        ("Run 30 km a month", .quantity(unitLabel: "km"), 30, .monthly),
    ])
    func typedShape(words: String, metric: GoalMetric, amount: Double, cadence: GoalCadence) throws {
        let shape = try #require(TypedGoalShape.infer(from: words))
        #expect(shape.metric == metric && shape.amount == amount && shape.cadence == cadence)
    }

    @Test("Words without a measurable amount stay a simple check-off", arguments: ["Call mom", "Finish chapter 3 of 2026", "Ship v2"])
    func noShape(words: String) {
        #expect(TypedGoalShape.infer(from: words) == nil)
    }

    @Test("Steps suggest Apple Health; a workout count is offered, not chosen")
    func healthSuggestion() {
        #expect(TrackingImporter.suitableSources(metric: .quantity(unitLabel: "steps"), category: .fitness).first == .healthSteps)
        #expect(!TrackingPolicy(for: stepGoal(createdAt: at(-1))).allowsManualCheckIn)
    }

    // MARK: Existing activity

    @Test("6,000 steps walked this morning count toward a 10,000-step goal made this afternoon")
    func sameDayActivityCounts() {
        let goal = stepGoal(createdAt: at(0, 15))
        let entries = TrackingImporter.entries(from: [steps(-1, 12_000), steps(0, 6000)], for: goal, now: at(0, 15.5), calendar: Self.utc)
        #expect(entries.map(\.value) == [6000], "today's total counts; yesterday's 12,000 steps don't")
        let status = engine.commitments.status(for: goal, entries: entries, asOf: at(0, 15.5))
        #expect(status.accumulated == 6000 && status.target == 10_000)
        #expect(engine.commitments.completions(for: goal, entries: entries, asOf: at(0, 15.5)).isEmpty)
    }

    @Test("A new goal is never completed for days before it existed, so no reward is backdated")
    func noRetroactiveCompletion() {
        let goal = stepGoal(createdAt: at(3, 9))
        let history = (0 ..< 3).map { steps($0, 14_000) }
        let entries = TrackingImporter.entries(from: history, for: goal, now: at(3, 9), calendar: Self.utc)
        #expect(entries.isEmpty)
        #expect(ConsistencyEngine.qualifyingDays(for: goal, entries: entries, calendar: Self.utc, now: at(3, 9)).isEmpty)
    }

    @Test("Lowering a target completes today if today now qualifies, and never the days before the edit")
    func targetEditIsNotRetroactive() {
        var goal = stepGoal(createdAt: at(-10))
        let history = (0 ... 3).map { steps($0, 7000) }
        let entries = TrackingImporter.entries(from: history, for: goal, now: at(3, 18), calendar: Self.utc)
        #expect(engine.commitments.completions(for: goal, entries: entries, asOf: at(3, 18)).isEmpty)

        goal.target = GoalTarget(metric: .quantity(unitLabel: "steps"), value: 5000, cadence: .daily)
        goal.targetSince = at(3, 18)
        let after = engine.commitments.completions(for: goal, entries: entries, asOf: at(3, 18))
        #expect(after.count == 1, "only Thursday, the day of the edit")
        #expect(after.first?.periodKey == engine.commitments.period(for: goal, containing: at(3)).key)
        #expect(ConsistencyEngine.qualifyingDays(for: goal, entries: entries, calendar: Self.utc, now: at(3, 18)) == [DayKey(
            at(3),
            calendar: Self.utc
        )])
    }

    @Test("A goal saved before targetSince existed decodes without it")
    func decodesWithoutTargetSince() throws {
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(stepGoal(createdAt: at(0)))) as? [String: Any])
        json["targetSince"] = nil
        let goal = try JSONDecoder().decode(Goal.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(goal.targetSince == nil)
    }

    // MARK: Completion announcements

    @Test("A completion is announced once per goal and period, and sensitive goals are never named")
    func announcementWording() throws {
        let goal = stepGoal(createdAt: at(-1))
        let entries = TrackingImporter.entries(from: [steps(0, 10_400)], for: goal, now: at(0, 20), calendar: Self.utc)
        let completion = try #require(engine.commitments.completions(for: goal, entries: entries, asOf: at(0, 20)).first)
        let announcement = CompletionAnnouncement.make(for: goal, completion: completion, calendar: engine.commitments)
        #expect(announcement.id == completion.id)
        #expect(announcement.title == "You hit 10,000 steps today!")
        #expect(announcement.body.contains("Apple Health"))

        let private_ = Goal(
            ownerID: me, title: "Stay sober", category: .recovery,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: at(-1)
        )
        let checkOff = ProgressEntry(goalID: private_.id, value: 1, recordedAt: at(0, 9))
        let done = try #require(engine.commitments.completions(for: private_, entries: [checkOff], asOf: at(0, 20)).first)
        let quiet = CompletionAnnouncement.make(for: private_, completion: done, calendar: engine.commitments)
        #expect(!quiet.title.contains("sober") && !quiet.body.contains("sober"))
    }
}
