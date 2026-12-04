import Foundation
import Testing
@testable import InItCore

/// Milo's actions, numbers and personalization: everything here is deterministic and owned by InIt.
@Suite("Milo actions and grounding")
struct MiloActionsTests {
    private let owner = UserID()
    private let now = Date(timeIntervalSince1970: 1_796_000_000) // fixed

    private func goal(
        _ title: String,
        _ value: Double,
        unit: String = "workouts",
        cadence: GoalCadence = .weekly,
        category: GoalCategory = .fitness
    ) -> Goal {
        Goal(
            ownerID: owner,
            title: title,
            category: category,
            target: GoalTarget(metric: .count(unitLabel: unit), value: value, cadence: cadence),
            createdAt: now.addingTimeInterval(-90 * 86_400)
        )
    }

    private func state(_ goal: Goal, done: Double = 0) -> MiloContext.GoalState {
        .init(goal: goal, snapshot: ProgressSnapshot(
            goalID: goal.id, periodStart: now, periodEnd: nil, accumulatedValue: done, targetValue: goal.target.value,
            currentStreak: nil, evidenceBreakdown: [:], entryCount: 0
        ))
    }

    private func planner(
        _ states: [MiloContext.GoalState],
        availability: MiloAvailability = .init(reminders: true, sharedGoals: true, focusSessions: true, achievements: true),
        adjustments: [AccountabilityAdjustment] = [],
        preferences: MiloPreferences = .none
    ) -> MiloActionPlanner {
        var context = MiloContext(displayName: "Sam", interests: [], goals: states, now: now)
        context.adjustments = adjustments
        return MiloActionPlanner(
            registry: MiloCapabilityRegistry(availability),
            preferences: preferences,
            sentGoals: states,
            context: context
        )
    }

    private let noSummary = { MiloWeekSummary(lines: [], entries: 0, activeDays: 0) }

    // MARK: Numbers come from InIt

    @Test("Five is too much: InIt offers three, never four or six")
    func fiveToThree() throws {
        let gym = goal("Gym", 5)
        let action = try #require(planner([state(gym)]).resolve(
            AIWireAction(kind: "adjust_goal", goal: "g1", option: "easier"),
            summary: noSummary
        ))
        guard case let .adjustGoal(id, _, from, to, _) = action else { Issue.record("wrong action")
            return
        }
        #expect(id == gym.id)
        #expect(from.value == 5)
        #expect(to.value == 3)
        #expect(MiloNumbers.target(to) == "3 workouts a week")
    }

    @Test("InIt's own computed suggestion wins over the generic step")
    func computedSuggestionWins() throws {
        let gym = goal("Gym", 5)
        let computed = AccountabilityAdjustment(
            goalID: gym.id,
            kind: .lowerTarget,
            from: 5,
            to: 2,
            periodsLooked: 4,
            periodsMet: 0,
            typical: 2
        )
        let action = try #require(planner([state(gym)], adjustments: [computed]).resolve(
            AIWireAction(kind: "adjust_goal", goal: "g1", option: "easier"),
            summary: noSummary
        ))
        guard case let .adjustGoal(_, _, _, to, reason) = action else { Issue.record("wrong action")
            return
        }
        #expect(to.value == 2)
        #expect(reason == "Target met in 0 of the last 4 weeks.")
    }

    @Test("Easier and harder steps are deterministic and bounded", arguments: [
        (1.0, nil as Double?, 2.0 as Double?), (2.0, 1.0, 3.0), (5.0, 3.0, 6.0), (10.0, 6.0, 12.0), (14.0, 8.0, nil as Double?),
    ])
    func steps(current: Double, easier: Double?, harder: Double?) {
        let target = GoalTarget(metric: .count(unitLabel: "workouts"), value: current, cadence: .weekly)
        #expect(MiloActionPlanner.easierTarget(target, suggestion: nil) == easier)
        #expect(MiloActionPlanner.harderTarget(target, suggestion: nil) == harder)
    }

    @Test("A completion goal has no easier or harder target")
    func completionHasNoStep() {
        let target = GoalTarget(metric: .completion, value: 1, cadence: .daily)
        #expect(MiloActionPlanner.easierTarget(target, suggestion: nil) == nil)
        #expect(MiloActionPlanner.harderTarget(target, suggestion: nil) == nil)
    }

    @Test("Unknown goal references, unknown options and unavailable actions are refused")
    func refusals() {
        let p = planner([state(goal("Gym", 5))], availability: .init())
        #expect(p.resolve(AIWireAction(kind: "adjust_goal", goal: "g9", option: "easier"), summary: noSummary) == nil)
        #expect(p.resolve(AIWireAction(kind: "adjust_goal", goal: "g1", option: "4"), summary: noSummary) == nil)
        #expect(
            p.resolve(AIWireAction(kind: "add_reminder", goal: "g1", option: "evening"), summary: noSummary) == nil,
            "reminders unavailable"
        )
        #expect(p.resolve(AIWireAction(kind: "shared_goal", goal: "g1"), summary: noSummary) == nil, "not in a circle")
        #expect(p.resolve(AIWireAction(kind: "delete_goal", goal: "g1"), summary: noSummary) == nil)
    }

    @Test("Reminder and focus times come from the option, then the person's preference, then a default")
    func timesAndLengths() throws {
        let gym = goal("Gym", 3)
        let evening = MiloPreferences(reminderTime: .morning, focusLength: .short)
        let p = planner([state(gym)], preferences: evening)
        let chosen = try #require(p.resolve(AIWireAction(kind: "add_reminder", goal: "g1", option: "evening"), summary: noSummary))
        #expect(chosen == .addReminder(goalID: gym.id, title: "Gym", time: ReminderTime(hour: 19, minute: 0)))
        let preferred = try #require(p.resolve(AIWireAction(kind: "add_reminder", goal: "g1"), summary: noSummary))
        #expect(preferred == .addReminder(goalID: gym.id, title: "Gym", time: ReminderTime(hour: 8, minute: 0)))
        let focus = try #require(p.resolve(AIWireAction(kind: "start_focus"), summary: noSummary))
        #expect(focus == .startFocus(minutes: 15, goalID: nil, goalTitle: nil))
    }

    // MARK: Capability registry

    @Test("The registry only offers what this person has")
    func registry() {
        let bare = MiloCapabilityRegistry(MiloAvailability())
        #expect(!bare.offers(.reminders) && !bare.offers(.sharedGoals) && !bare.offers(.focusSessions))
        #expect(Set(bare.actions) == [.createGoal, .adjustGoal, .weeklySummary])
        #expect(!bare.summary.contains("remind"))
        let full = MiloCapabilityRegistry(MiloAvailability(
            reminders: true,
            circles: true,
            sharedGoals: true,
            focusSessions: true,
            achievements: true,
            preferences: true
        ))
        #expect(Set(full.actions) == Set(MiloActionKind.allCases))
        #expect(full.summary.contains("remind you"))
    }

    @Test("State-changing actions are marked as such")
    func stateChanging() {
        #expect(MiloActionKind.adjustGoal.isStateChanging && MiloActionKind.addReminder.isStateChanging && MiloActionKind.sharedGoal
            .isStateChanging)
        #expect(!MiloActionKind.weeklySummary.isStateChanging && !MiloActionKind.showAchievements.isStateChanging)
    }

    // MARK: Intents without a model

    @Test("Common requests map to the right action without a model", arguments: [
        ("What did I accomplish this week?", "weekly_summary", nil as String?, nil as String?),
        ("five days at the gym is too much", "adjust_goal", "g1", "easier"),
        ("I keep forgetting to read", "add_reminder", "g2", nil),
        ("remind me in the evening to read", "add_reminder", "g2", "evening"),
        ("I have an exam tomorrow", "start_focus", "g3", "standard"),
        ("I want to go running with friends", "shared_goal", "g1", nil),
    ])
    func intents(message: String, kind: String, ref: String?, option: String?) {
        let goals = [
            goal("Gym", 5),
            goal("Read", 20, unit: "pages", cadence: .daily, category: .reading),
            goal("Study", 3, unit: "sessions", category: .education)
        ]
        #expect(MiloActionIntent.detect(message, goals: goals) == .action(AIWireAction(kind: kind, goal: ref, option: option)))
    }

    @Test("'What can you do' is answered from the registry")
    func capabilitiesIntent() {
        #expect(MiloActionIntent.detect("what can you help with?", goals: []) == .capabilities)
        #expect(MiloActionIntent.detect("tell me a joke", goals: []) == nil)
    }

    @Test("Without a clear goal, 'too much' picks the goal InIt flagged as overambitious")
    func overambitiousReference() {
        let goals = [goal("Gym", 5), goal("Piano", 4, unit: "sessions", category: .music)]
        let flagged = [MiloPattern(kind: .overambitious, goalID: goals[1].id, evidence: "")]
        #expect(MiloActionIntent.detect("it's all too much", goals: goals, patterns: flagged) == .action(AIWireAction(
            kind: "adjust_goal",
            goal: "g2",
            option: "easier"
        )))
        #expect(MiloActionIntent.detect("it's all too much", goals: goals) == nil, "no guess between two goals")
    }

    // MARK: Device-side grounding

    private var payload: AIContextPayload {
        var p = AIContextPayload()
        p.goals = [.init(
            title: "Run a 5K",
            category: "fitness",
            cadence: "weekly",
            metric: "count",
            target: 5,
            unit: "workouts",
            progress: 2,
            done: false,
            dueToday: true,
            streak: 3,
            recent: nil
        )]
        p.adjustments = [.init(ref: "g1", kind: "lower_target", from: 5, to: 3)]
        return p
    }

    @Test("A sentence with a number InIt didn't send is removed", arguments: ["4", "6"])
    func inventedNumberRemoved(number: String) {
        let text = "How about \(number) a week? You're building something real."
        #expect(MiloReplyGrounding.check(text, payload: payload) == "You're building something real.")
    }

    @Test("InIt's own figures and digits in titles stay")
    func groundedNumbersStay() {
        let text = "Run a 5K is at 2 of 5. Would 3 feel lighter?"
        #expect(MiloReplyGrounding.check(text, payload: payload) == text)
    }

    @Test("Claims that a suggestion already happened are removed")
    func claimsRemoved() {
        #expect(MiloReplyGrounding.check("I've lowered your target to 3. Want to try it?", payload: payload) == "Want to try it?")
        #expect(MiloReplyGrounding.check("Your target is now 3.", payload: payload) == nil)
    }

    // MARK: Weekly summary

    @Test("The weekly summary counts only what was logged")
    func weeklySummary() {
        let read = goal("Read", 10, unit: "pages", cadence: .daily, category: .reading)
        let entries = (0 ..< 3).map { ProgressEntry(
            goalID: read.id,
            value: 10,
            recordedAt: now.addingTimeInterval(-Double($0) * 86_400 - 3600)
        ) }
        let summary = MiloWeekSummarizer.summarize(
            goals: [state(read)],
            entries: [read.id: entries],
            calendar: CommitmentCalendar(calendar: Calendar(identifier: .gregorian)),
            now: now
        )
        #expect(summary.entries == 3)
        #expect(summary.activeDays == 3)
        #expect(summary.lines.first?.figure.hasPrefix("3 of ") == true)
        let empty = MiloWeekSummarizer.summarize(goals: [state(read)], entries: [:], calendar: CommitmentCalendar(), now: now)
        #expect(empty.entries == 0 && empty.sentence.hasPrefix("Nothing logged"))
    }

    // MARK: Patterns

    private func entries(for goal: Goal, hours: [Int]) -> [ProgressEntry] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return hours.enumerated().map { index, hour in
            let day = calendar.startOfDay(for: now.addingTimeInterval(-Double(index + 1) * 86_400))
            return ProgressEntry(goalID: goal.id, value: 1, recordedAt: day.addingTimeInterval(Double(hour) * 3600))
        }
    }

    @Test("Patterns need enough check-ins, are tentative, and respect dismissals")
    func patterns() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let gym = goal("Gym", 3)
        let evenings = entries(for: gym, hours: [19, 20, 18, 21, 19, 20, 18, 19, 9])
        let found = MiloPatternDetector.detect(goals: [gym], entries: [gym.id: evenings], adjustments: [], calendar: calendar, now: now)
        #expect(found.map(\.kind).contains(.eveningPerson))
        #expect(found.first { $0.kind == .eveningPerson }?.evidence == "8 of 9 check-ins after 5 pm")
        #expect(MiloPattern.Kind.eveningPerson.phrase.contains("seem"))
        let few = MiloPatternDetector.detect(
            goals: [gym],
            entries: [gym.id: Array(evenings.prefix(5))],
            adjustments: [],
            calendar: calendar,
            now: now
        )
        #expect(few.isEmpty)
        let dismissed = MiloPatternDetector.detect(
            goals: [gym],
            entries: [gym.id: evenings],
            adjustments: [],
            calendar: calendar,
            now: now,
            dismissed: [.eveningPerson]
        )
        #expect(!dismissed.map(\.kind).contains(.eveningPerson))
    }

    @Test("Health-derived goals never feed a pattern")
    func healthExcluded() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        var steps = goal("Steps", 5)
        steps.healthKind = HealthGoalKind.allCases.first
        let found = MiloPatternDetector.detect(
            goals: [steps],
            entries: [steps.id: entries(for: steps, hours: Array(repeating: 19, count: 10))],
            adjustments: [],
            calendar: calendar,
            now: now
        )
        #expect(found.isEmpty)
    }

    @Test("Confirming a pattern makes it an explicit preference")
    func adopt() {
        var preferences = MiloPreferences.none
        preferences.adopt(.eveningPerson)
        preferences.adopt(.shortFocus)
        #expect(preferences.reminderTime == .evening && preferences.focusLength == .short)
    }

    @Test("Exactly one reads as one: '1 workout a week', never '1 workouts'")
    func singularUnits() {
        let one = GoalTarget(metric: .count(unitLabel: "workouts"), value: 1, cadence: .weekly)
        #expect(MiloNumbers.target(one) == "1 workout a week")
        #expect(MiloNumbers.amount(1, metric: .count(unitLabel: "glasses")) == "1 glass")
        #expect(MiloNumbers.amount(1, metric: .count(unitLabel: "km")) == "1 km")
        #expect(MiloNumbers.amount(1, metric: .count(unitLabel: "class")) == "1 class")
        #expect(MiloNumbers.amount(2, metric: .count(unitLabel: "workouts")) == "2 workouts")
    }

    @Test("Goal names are matched whatever their capitalisation in the message")
    func referenceIgnoresCase() {
        let goals = [goal("Read", 10, unit: "pages", category: .reading), goal("Spanish lessons", 3, unit: "lessons", category: .education)]
        #expect(MiloActionIntent.reference(in: "Spanish feels like a lot right now", goals: goals, patterns: []) == "g2")
    }

    @Test("A card's own introduction is about that card and has no numbers")
    func introductions() {
        let from = GoalTarget(metric: .count(unitLabel: "workouts"), value: 5, cadence: .weekly)
        let to = GoalTarget(metric: .count(unitLabel: "workouts"), value: 3, cadence: .weekly)
        let lighter = MiloAction.adjustGoal(goalID: GoalID(), title: "Gym", from: from, to: to, reason: "")
        #expect(lighter.introduction.contains("lighter version of Gym"))
        let reminder = MiloAction.addReminder(goalID: GoalID(), title: "Read", time: ReminderTime(hour: 19, minute: 0))
        #expect(reminder.introduction.contains("Read"))
        #expect(!lighter.introduction.contains { $0.isNumber } && !reminder.introduction.contains { $0.isNumber })
    }
}
