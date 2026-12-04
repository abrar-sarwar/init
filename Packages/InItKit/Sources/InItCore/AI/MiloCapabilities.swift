import Foundation

// MARK: Capability registry

/// Something InIt offers. Milo may only talk about, and act on, what the registry says this person has.
/// Mirrors `FEATURES` in `supabase/functions/_shared/ai/tasks.ts`.
public enum MiloCapability: String, Sendable, CaseIterable, Codable {
    case goals
    case manualTracking = "manual_tracking"
    case automaticTracking = "automatic_tracking"
    case dailyCommitments = "daily_commitments"
    case weeklyCommitments = "weekly_commitments"
    case monthlyCommitments = "monthly_commitments"
    case circles
    case sharedGoals = "shared_goals"
    case focusSessions = "focus_sessions"
    case achievements
    case reminders
    case preferences
    case progressHistory = "progress_history"

    /// How Milo describes it on the device ("What can you help with?").
    public var summary: String {
        switch self {
        case .goals: "set up a goal from what you tell me"
        case .manualTracking: "log progress yourself"
        case .automaticTracking: "count some goals automatically from connected sources"
        case .dailyCommitments, .weeklyCommitments, .monthlyCommitments: "keep daily, weekly or monthly commitments"
        case .circles: "keep goals alongside a circle"
        case .sharedGoals: "start a shared commitment with friends"
        case .focusSessions: "start a focus session"
        case .achievements: "show your achievements"
        case .reminders: "remind you on a goal's days"
        case .preferences: "remember how you like to be supported"
        case .progressHistory: "sum up your week from what you logged"
        }
    }
}

/// Actions Milo can offer in a conversation. The model may pick one by name; InIt builds it from its own data
/// (`MiloActionPlanner`), the person confirms state changes in a card, and the app's normal path carries it out.
/// Mirrors `ACTION_KINDS` in `tasks.ts`.
public enum MiloActionKind: String, Sendable, CaseIterable, Codable {
    case createGoal = "create_goal"
    case adjustGoal = "adjust_goal"
    case startFocus = "start_focus"
    case weeklySummary = "weekly_summary"
    case addReminder = "add_reminder"
    case sharedGoal = "shared_goal"
    case showAchievements = "show_achievements"

    /// Changes something the person owns. These always wait for an explicit confirmation.
    public var isStateChanging: Bool {
        switch self {
        case .createGoal, .adjustGoal, .addReminder, .sharedGoal, .startFocus: true
        case .weeklySummary, .showAchievements: false
        }
    }

    public var needsGoal: Bool {
        self == .adjustGoal || self == .addReminder || self == .sharedGoal
    }

    public var requires: MiloCapability {
        switch self {
        case .createGoal, .adjustGoal: .goals
        case .startFocus: .focusSessions
        case .weeklySummary: .progressHistory
        case .addReminder: .reminders
        case .sharedGoal: .sharedGoals
        case .showAchievements: .achievements
        }
    }
}

/// What this build and this person can actually use, read from `AppDependencies` by the composition side.
public struct MiloAvailability: Sendable, Hashable {
    public var reminders: Bool
    public var circles: Bool
    public var sharedGoals: Bool
    public var focusSessions: Bool
    public var achievements: Bool
    public var automaticTracking: Bool
    public var preferences: Bool

    public init(
        reminders: Bool = false, circles: Bool = false, sharedGoals: Bool = false, focusSessions: Bool = false,
        achievements: Bool = false, automaticTracking: Bool = false, preferences: Bool = false
    ) {
        self.reminders = reminders
        self.circles = circles
        self.sharedGoals = sharedGoals
        self.focusSessions = focusSessions
        self.achievements = achievements
        self.automaticTracking = automaticTracking
        self.preferences = preferences
    }
}

/// The single list of what Milo can help with. Pure and deterministic.
public struct MiloCapabilityRegistry: Sendable, Hashable {
    public let capabilities: [MiloCapability]

    public init(_ availability: MiloAvailability) {
        var list: [MiloCapability] = [.goals, .manualTracking, .dailyCommitments, .weeklyCommitments, .monthlyCommitments, .progressHistory]
        if availability.automaticTracking {
            list.append(.automaticTracking)
        }
        if availability.circles {
            list.append(.circles)
        }
        if availability.sharedGoals {
            list.append(.sharedGoals)
        }
        if availability.focusSessions {
            list.append(.focusSessions)
        }
        if availability.achievements {
            list.append(.achievements)
        }
        if availability.reminders {
            list.append(.reminders)
        }
        if availability.preferences {
            list.append(.preferences)
        }
        capabilities = list
    }

    public func offers(_ capability: MiloCapability) -> Bool {
        capabilities.contains(capability)
    }

    /// Actions whose capability is available.
    public var actions: [MiloActionKind] {
        MiloActionKind.allCases.filter { offers($0.requires) }
    }

    /// A plain answer to "what can you help with?", built from the registry only.
    public var summary: String {
        let items = [MiloCapability.goals, .progressHistory, .focusSessions, .reminders, .sharedGoals, .achievements, .preferences]
            .filter(offers).map(\.summary)
        let list = items.count > 1 ? items.dropLast().joined(separator: ", ") + " and " + items.last! : items.first ?? ""
        return "Here, I can \(list). I only suggest: you confirm anything that changes."
    }
}

// MARK: Actions

/// An action as the gateway returns it: a kind, a goal reference and a qualifier. Never a number.
public struct AIWireAction: Codable, Sendable, Hashable {
    public let kind: String
    public let goal: String?
    public let option: String?

    public init(kind: String, goal: String? = nil, option: String? = nil) {
        self.kind = kind
        self.goal = goal
        self.option = option
    }
}

/// A person's verified week, computed from their own entries. Nothing in it comes from a model.
public struct MiloWeekSummary: Sendable, Hashable {
    public struct Line: Sendable, Hashable, Identifiable {
        public let goalID: GoalID
        public let title: String
        /// "4 of 5 days", "3 of 3 workouts".
        public let figure: String
        public let isMet: Bool
        public var id: GoalID {
            goalID
        }

        public init(goalID: GoalID, title: String, figure: String, isMet: Bool) {
            self.goalID = goalID
            self.title = title
            self.figure = figure
            self.isMet = isMet
        }
    }

    public let lines: [Line]
    /// Entries logged in the last seven days.
    public let entries: Int
    /// Days in the last seven with anything logged.
    public let activeDays: Int

    public init(lines: [Line], entries: Int, activeDays: Int) {
        self.lines = lines
        self.entries = entries
        self.activeDays = activeDays
    }

    /// Milo's line about it. Every figure is read off the summary.
    public var sentence: String {
        guard entries > 0 else {
            return "Nothing logged in the last seven days yet. That's fine: one small check-in starts it again."
        }
        let met = lines.count(where: \.isMet)
        let days = activeDays == 1 ? "1 day" : "\(activeDays) days"
        let metText = lines.isEmpty ? "" : " \(met) of \(lines.count) \(lines.count == 1 ? "commitment" : "commitments") on track."
        return "Here's your week from what you logged: something on \(days).\(metText)"
    }
}

/// An action built by InIt, with InIt's own numbers. What the person sees in a card and confirms.
public enum MiloAction: Sendable, Hashable {
    /// InIt's own words introducing the card, used when the reply text didn't come from a model that chose this
    /// action, so the bubble and the card are always about the same thing. No numbers: the card shows them.
    public var introduction: String {
        switch self {
        case .createGoal:
            "Tell me what you'd like to work on and I'll draft a goal you can edit."
        case let .adjustGoal(_, title, from, to, _):
            to.value < from.value
                ? "Here's a lighter version of \(title). Nothing changes unless you tap Change."
                : "Here's a step up for \(title). Nothing changes unless you tap Change."
        case let .addReminder(_, title, _):
            "A reminder could help with \(title). It's only set if you tap Set reminder."
        case .startFocus:
            "A short, protected block can help. Want to start one?"
        case .weeklySummary:
            "Here's your week, from what you logged."
        case let .sharedGoal(_, title):
            "\(title) could be easier with others. You choose who's invited."
        case .showAchievements:
            "Here's everything you've earned so far."
        }
    }

    case createGoal
    /// `reason` says where the number came from, in InIt's words ("met in 1 of the last 4 weeks").
    case adjustGoal(goalID: GoalID, title: String, from: GoalTarget, to: GoalTarget, reason: String)
    case startFocus(minutes: Int, goalID: GoalID?, goalTitle: String?)
    case weeklySummary(MiloWeekSummary)
    case addReminder(goalID: GoalID, title: String, time: ReminderTime)
    case sharedGoal(goalID: GoalID, title: String)
    case showAchievements

    public var kind: MiloActionKind {
        switch self {
        case .createGoal: .createGoal
        case .adjustGoal: .adjustGoal
        case .startFocus: .startFocus
        case .weeklySummary: .weeklySummary
        case .addReminder: .addReminder
        case .sharedGoal: .sharedGoal
        case .showAchievements: .showAchievements
        }
    }
}

/// Turns a chosen action kind into a concrete action using only InIt's data, and validates it.
/// The model's part ends at "adjust_goal, g1, easier"; how much easier is decided here.
public struct MiloActionPlanner: Sendable {
    public let registry: MiloCapabilityRegistry
    public let preferences: MiloPreferences
    /// Goals in the order they were sent (`g1` is the first).
    public let sentGoals: [MiloContext.GoalState]
    public let context: MiloContext

    public init(registry: MiloCapabilityRegistry, preferences: MiloPreferences, sentGoals: [MiloContext.GoalState], context: MiloContext) {
        self.registry = registry
        self.preferences = preferences
        self.sentGoals = sentGoals
        self.context = context
    }

    /// Per-period ceilings: a target above these is never offered (same values as the gateway's `GOAL_CEILINGS`).
    public static func ceiling(for metric: GoalMetric, cadence: GoalCadence) -> Double? {
        let column: Int
        switch cadence {
        case .daily: column = 0
        case .weekly: column = 1
        case .monthly: column = 2
        case .total: return nil
        }
        switch metric {
        case .count: return [20, 14, 60][column]
        case .duration: return [180, 900, 3000][column] * 60.0
        case .quantity: return [100_000, 300_000, 1_000_000][column]
        case .completion: return 1
        }
    }

    /// A lighter target: InIt's own computed suggestion when it has one, otherwise about 60% of the current
    /// one (5 → 3), rounded to whole units, never below the smallest step.
    public static func easierTarget(_ target: GoalTarget, suggestion: AccountabilityAdjustment?) -> Double? {
        if let suggestion, suggestion.kind == .lowerTarget, suggestion.to > 0, suggestion.to < target.value {
            return suggestion.to
        }
        let step: Double = target.metric == .duration ? 300 : 1 // five minutes, or one unit
        guard target.metric != .completion, target.value > step else { return nil }
        let lighter = max(step, (target.value * 0.6 / step).rounded() * step)
        return lighter < target.value ? lighter : nil
    }

    /// A slightly bigger target: InIt's computed suggestion when it has one, otherwise one step up (about 20%).
    public static func harderTarget(_ target: GoalTarget, suggestion: AccountabilityAdjustment?) -> Double? {
        if let suggestion, suggestion.kind == .raiseTarget, suggestion.to > target.value {
            return suggestion.to
        }
        let step: Double = target.metric == .duration ? 300 : 1
        guard target.metric != .completion else { return nil }
        let bigger = max(target.value + step, (target.value * 1.2 / step).rounded() * step)
        if let limit = ceiling(for: target.metric, cadence: target.cadence), bigger > limit {
            return nil
        }
        return bigger
    }

    public static func focusMinutes(_ option: String?, preferences: MiloPreferences) -> Int {
        switch option ?? preferences.focusLength?.rawValue {
        case "short": 15
        case "long": 50
        default: 25
        }
    }

    public static func reminderTime(_ option: String?, preferences: MiloPreferences) -> ReminderTime {
        switch option ?? preferences.reminderTime?.rawValue {
        case "morning": ReminderTime(hour: 8, minute: 0)
        case "midday": ReminderTime(hour: 12, minute: 30)
        default: ReminderTime(hour: 19, minute: 0)
        }
    }

    private func goal(_ ref: String?) -> MiloContext.GoalState? {
        guard let ref, ref.hasPrefix("g"), let index = Int(ref.dropFirst()), index >= 1, index <= sentGoals.count else { return nil }
        return sentGoals[index - 1]
    }

    /// The action, or nil when it isn't available, names an unknown goal, or would not be a valid change.
    public func resolve(_ wire: AIWireAction, summary: () -> MiloWeekSummary) -> MiloAction? {
        guard let kind = MiloActionKind(rawValue: wire.kind), registry.actions.contains(kind) else { return nil }
        let state = goal(wire.goal)
        if kind.needsGoal, state == nil {
            return nil
        }
        switch kind {
        case .createGoal:
            return .createGoal
        case .adjustGoal:
            guard let goal = state?.goal, !goal.isArchived else { return nil }
            let suggestion = context.adjustments.first { $0.goalID == goal.id }
            let value: Double? = switch wire.option {
            case "easier": Self.easierTarget(goal.target, suggestion: suggestion)
            case "harder": Self.harderTarget(goal.target, suggestion: suggestion)
            default: nil
            }
            guard let value, value > 0, value != goal.target.value else { return nil }
            let to = GoalTarget(metric: goal.target.metric, value: value, cadence: goal.target.cadence, bound: goal.target.bound)
            let period = goal.target.cadence == .daily ? "days" : goal.target.cadence == .weekly ? "weeks" : "months"
            let reason = if let suggestion, suggestion.to == value {
                "Target met in \(suggestion.periodsMet) of the last \(suggestion.periodsLooked) \(period)."
            } else if value < goal.target.value {
                "A lighter step you can build back up from."
            } else {
                "One step up from where you are."
            }
            return .adjustGoal(goalID: goal.id, title: goal.title, from: goal.target, to: to, reason: reason)
        case .startFocus:
            return .startFocus(
                minutes: Self.focusMinutes(wire.option, preferences: preferences),
                goalID: state?.goal.id,
                goalTitle: state?.goal.title
            )
        case .weeklySummary:
            return .weeklySummary(summary())
        case .addReminder:
            guard let goal = state?.goal, !goal.isArchived, goal.target.cadence.isRecurring else { return nil }
            let time = Self.reminderTime(wire.option, preferences: preferences)
            let existing = goal.schedule?.reminders ?? []
            if existing.contains(time) || existing.count >= GoalSchedule.maximumReminders {
                return nil
            }
            return .addReminder(goalID: goal.id, title: goal.title, time: time)
        case .sharedGoal:
            guard let goal = state?.goal, !goal.isArchived else { return nil }
            return .sharedGoal(goalID: goal.id, title: goal.title)
        case .showAchievements:
            return .showAchievements
        }
    }
}

/// Recognises, without a model, requests that have one right answer in the app. Weekly summaries and
/// "what can you do" are answered on the device with no inference at all; the others give built-in Milo
/// (and a live reply that missed it) the right action.
public enum MiloActionIntent {
    public enum Match: Sendable, Equatable {
        case capabilities
        case action(AIWireAction)
    }

    private static func has(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// `goals` are the sent goals' titles, in `g1…` order.
    public static func detect(_ message: String, goals: [Goal], patterns: [MiloPattern] = []) -> Match? {
        let text = message.lowercased()
        if has(text, #"\bwhat (?:can|do) you (?:do|help)|what can i (?:do|use) (?:here|in (?:the app|init))|how can you help\b"#) {
            return .capabilities
        }
        if has(
            text,
            #"\b(?:what did i (?:do|accomplish|get done|achieve|manage)|how (?:was|did) my week|my week so far|week(?:ly)? (?:summary|recap)|summar(?:y|ise|ize) (?:my|this) week)\b"#
        ) {
            return .action(AIWireAction(kind: MiloActionKind.weeklySummary.rawValue))
        }
        let ref = reference(in: text, goals: goals, patterns: patterns)
        if has(
            text,
            #"\b(?:too (?:much|many|hard|ambitious|big)|can'?t keep up|overwhelm|burn(?:ing|t)? out|scale (?:it )?back|lower (?:it|my|the))\b"#
        ) {
            return ref.map { .action(AIWireAction(kind: MiloActionKind.adjustGoal.rawValue, goal: $0, option: "easier")) }
        }
        if has(text, #"\b(?:too easy|more of a challenge|push (?:me|myself) (?:more|harder)|step (?:it )?up)\b"#) {
            return ref.map { .action(AIWireAction(kind: MiloActionKind.adjustGoal.rawValue, goal: $0, option: "harder")) }
        }
        if has(text, #"\b(?:keep forgetting|i forget|forgot again|remind me)\b"#) {
            let option = has(text, #"\bmorning\b"#) ? "morning" : has(text, #"\b(?:lunch|midday|noon)\b"#) ? "midday" : has(
                text,
                #"\b(?:evening|night|after work)\b"#
            ) ? "evening" : nil
            return ref.map { .action(AIWireAction(kind: MiloActionKind.addReminder.rawValue, goal: $0, option: option)) }
        }
        if has(text, #"\b(?:exam|test|quiz|deadline|essay|presentation|interview)\b"#), has(
            text,
            #"\b(?:tomorrow|tonight|today|this week|soon)\b"#
        ) || has(text, #"\bstudy\b"#) {
            let study = goals.firstIndex { $0.category == .education || $0.category == .programming }.map { "g\($0 + 1)" }
            return .action(AIWireAction(kind: MiloActionKind.startFocus.rawValue, goal: study, option: "standard"))
        }
        if has(text, #"\b(?:focus|concentrate|lock in|deep work)\b"#) {
            let option = has(text, #"\b(?:quick|short|little)\b"#) ? "short" : has(text, #"\b(?:long|deep)\b"#) ? "long" : nil
            return .action(AIWireAction(kind: MiloActionKind.startFocus.rawValue, goal: ref, option: option))
        }
        if has(text, #"\b(?:with (?:my )?(?:friends?|buddy|partner|circle)|together|accountability partner|join me)\b"#) {
            return ref.map { .action(AIWireAction(kind: MiloActionKind.sharedGoal.rawValue, goal: $0)) }
        }
        if has(text, #"\b(?:my )?(?:achievements|badges|trophies)\b"#) {
            return .action(AIWireAction(kind: MiloActionKind.showAchievements.rawValue))
        }
        return nil
    }

    /// The goal a message is about: a title or category word it names, otherwise the one goal InIt flagged as
    /// overambitious, otherwise the only goal there is.
    static func reference(in text: String, goals: [Goal], patterns: [MiloPattern]) -> String? {
        let words = Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 3 })
        let stop: Set = ["the", "and", "for", "goal", "day", "days", "week", "every", "more", "less", "with", "my", "too", "much"]
        for (index, goal) in goals.enumerated() {
            let titleWords = Set(goal.title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)).subtracting(stop)
            if !titleWords.isDisjoint(with: words) {
                return "g\(index + 1)"
            }
        }
        let synonyms: [GoalCategory: [String]] = [
            .fitness: ["gym", "workout", "workouts", "exercise", "lift", "lifting", "run", "running", "training"],
            .reading: ["read", "reading", "book", "books", "pages"],
            .education: ["study", "studying", "class", "homework", "exam"],
            .sleep: ["sleep", "bed", "bedtime"],
            .music: ["practice", "piano", "guitar"],
            .programming: ["code", "coding"],
        ]
        for (index, goal) in goals.enumerated() where !(synonyms[goal.category] ?? []).filter(words.contains).isEmpty {
            return "g\(index + 1)"
        }
        if let flagged = patterns.first(where: { $0.kind == .overambitious })?.goalID,
           let index = goals.firstIndex(where: { $0.id == flagged }) {
            return "g\(index + 1)"
        }
        return goals.count == 1 ? "g1" : nil
    }
}

// MARK: Weekly summary

public enum MiloWeekSummarizer {
    /// The last seven days, from the person's own entries and InIt's commitment calendar.
    public static func summarize(
        goals: [MiloContext.GoalState],
        entries: [GoalID: [ProgressEntry]],
        calendar: CommitmentCalendar,
        now: Date
    ) -> MiloWeekSummary {
        let start = calendar.calendar.startOfDay(for: now.addingTimeInterval(-6 * 86_400))
        let week = DateInterval(start: start, end: now)
        var lines: [MiloWeekSummary.Line] = []
        var count = 0
        var days: Set<Date> = []
        for state in goals where !state.goal.isArchived {
            let goal = state.goal
            let recent = (entries[goal.id] ?? []).filter { week.contains($0.recordedAt) }
            count += recent.count
            for entry in recent {
                days.insert(calendar.calendar.startOfDay(for: entry.recordedAt))
            }
            switch goal.target.cadence {
            case .daily:
                let periods = calendar.periods(for: goal, entries: entries[goal.id] ?? [], in: week, asOf: now)
                    .filter { $0.state != .upcoming }
                guard !periods.isEmpty else { continue }
                let met = periods.count { $0.state == .completed }
                lines.append(.init(
                    goalID: goal.id,
                    title: goal.title,
                    figure: "\(met) of \(periods.count) days",
                    isMet: met == periods.count
                ))
            default:
                let snapshot = state.snapshot
                lines.append(.init(
                    goalID: goal.id,
                    title: goal.title,
                    figure: "\(MiloNumbers.amount(snapshot.accumulatedValue, metric: goal.target.metric, unit: false)) of \(MiloNumbers.amount(snapshot.targetValue, metric: goal.target.metric))",
                    isMet: snapshot.isComplete
                ))
            }
        }
        return MiloWeekSummary(lines: lines, entries: count, activeDays: days.count)
    }
}

/// How InIt writes its own figures in Milo's cards and lines. The single formatter for numbers Milo shows.
public enum MiloNumbers {
    public static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    /// "5 workouts", "30 min", "done". `unit: false` leaves the unit off ("3 of 5 workouts").
    public static func amount(_ value: Double, metric: GoalMetric, unit: Bool = true) -> String {
        switch metric {
        case .completion: value >= 1 ? "done" : "not yet"
        case .duration: unit ? "\(number(value / 60)) min" : number(value / 60)
        case let .count(label), let .quantity(label): unit ? "\(number(value)) \(value == 1 ? singular(label) : label)" : number(value)
        }
    }

    /// The unit for exactly one: "workouts" → "workout", "glasses" → "glass", "km" and "minutes of yoga" as they are.
    /// Same rule as the gateway's `amount` (grounding.ts).
    static func singular(_ label: String) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        guard !trimmed.contains(" "), trimmed.count > 2 else { return trimmed }
        if trimmed.hasSuffix("sses") {
            return String(trimmed.dropLast(2))
        }
        if trimmed.hasSuffix("s"), !trimmed.hasSuffix("ss") {
            return String(trimmed.dropLast())
        }
        return trimmed
    }

    /// "5 workouts a week", "20 min a day".
    public static func target(_ target: GoalTarget) -> String {
        let per: String = switch target.cadence {
        case .daily: " a day"
        case .weekly: " a week"
        case .monthly: " a month"
        case .total: " in total"
        }
        return amount(target.value, metric: target.metric) + (target.metric == .completion ? "" : per)
    }
}
