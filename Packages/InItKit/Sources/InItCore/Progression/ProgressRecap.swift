import Foundation

/// A look back at what someone has actually done: the numbers behind a shareable recap.
/// Every figure is counted from recorded progress. Nothing is estimated, rounded up or invented,
/// and an empty history produces an honest empty recap rather than a flattering one.
public struct ProgressRecap: Sendable, Hashable {
    public struct Highlight: Sendable, Hashable, Identifiable {
        public let label: String
        public let value: String
        public var id: String {
            label
        }
    }

    /// The day of the first recorded progress. `nil` when nothing has been recorded.
    public let since: Date?
    public let checkIns: Int
    /// Distinct days on which something was recorded.
    public let activeDays: Int
    public let goals: Int
    /// Goals whose current period is complete right now.
    public let goalsDoneNow: Int
    /// The longest run currently alive on any recurring goal.
    public let bestStreak: Int
    /// Minutes logged on timed goals.
    public let minutes: Int
    public let topCategory: GoalCategory?

    public var isEmpty: Bool {
        checkIns == 0
    }

    public init(goals: [Goal], entries: [GoalID: [ProgressEntry]], now: Date, engine: ProgressionEngine = ProgressionEngine()) {
        let calendar = engine.calendar
        let owned = Set(goals.map(\.id))
        let all = entries.filter { owned.contains($0.key) }.values.flatMap { $0 }.filter { $0.recordedAt <= now }
        since = all.map(\.recordedAt).min().map { calendar.startOfDay(for: $0) }
        checkIns = all.count
        activeDays = Set(all.map { calendar.startOfDay(for: $0.recordedAt) }).count
        self.goals = goals.count
        var done = 0, streak = 0, seconds = 0.0
        var perCategory: [GoalCategory: Int] = [:]
        for goal in goals {
            let own = (entries[goal.id] ?? []).filter { $0.recordedAt <= now }
            let snapshot = engine.snapshot(for: goal, entries: own, asOf: now)
            if snapshot.isComplete {
                done += 1
            }
            streak = max(streak, snapshot.currentStreak ?? 0)
            if case .duration = goal.target.metric {
                seconds += own.reduce(0) { $0 + $1.value }
            }
            perCategory[goal.category, default: 0] += own.count
        }
        goalsDoneNow = done
        bestStreak = streak
        minutes = Int((seconds / 60).rounded())
        // Ties go to the category named first alphabetically, so the result is stable.
        topCategory = perCategory.filter { $0.value > 0 }.max { lhs, rhs in
            lhs.value == rhs.value ? lhs.key.rawValue > rhs.key.rawValue : lhs.value < rhs.value
        }?.key
    }

    /// The line across the top of the recap, chosen by what is true.
    public var headline: String {
        if isEmpty {
            return "Every big thing starts somewhere."
        }
        if activeDays >= 7 {
            return "You kept showing up."
        }
        if checkIns >= 10 {
            return "Small steps added up."
        }
        return "Look how far you've grown."
    }

    /// The figures worth showing, largest facts first. Zero-valued facts are left out.
    public var highlights: [Highlight] {
        var result: [Highlight] = []
        if checkIns > 0 {
            result.append(Highlight(label: checkIns == 1 ? "check-in" : "check-ins", value: "\(checkIns)"))
        }
        if activeDays > 0 {
            result.append(Highlight(label: activeDays == 1 ? "day you showed up" : "days you showed up", value: "\(activeDays)"))
        }
        if bestStreak >= 2 {
            result.append(Highlight(label: "in a row, and counting", value: "\(bestStreak)"))
        }
        if minutes > 0 {
            result.append(Highlight(label: minutes == 1 ? "minute of focus" : "minutes of focus", value: minutes.formatted()))
        }
        if goals > 0 {
            result.append(Highlight(label: goals == 1 ? "goal in motion" : "goals in motion", value: "\(goals)"))
        }
        return result
    }
}

/// A circle's shared effort, counted only from goals members chose to share with that circle.
public struct CircleRecap: Sendable, Hashable {
    public let circleName: String
    public let memberCount: Int
    /// Members with at least one goal shared with the circle.
    public let contributors: Int
    public let sharedGoals: Int
    public let checkIns: Int
    public let goalsDoneNow: Int

    public init(circleName: String, memberCount: Int, contributors: Int, sharedGoals: Int, checkIns: Int, goalsDoneNow: Int) {
        self.circleName = circleName
        self.memberCount = max(0, memberCount)
        self.contributors = max(0, contributors)
        self.sharedGoals = max(0, sharedGoals)
        self.checkIns = max(0, checkIns)
        self.goalsDoneNow = max(0, goalsDoneNow)
    }

    public var isEmpty: Bool {
        checkIns == 0
    }

    public var headline: String {
        isEmpty ? "Growing starts together." : "Better together."
    }

    public var highlights: [ProgressRecap.Highlight] {
        var result: [ProgressRecap.Highlight] = []
        if checkIns > 0 {
            result.append(.init(label: checkIns == 1 ? "shared check-in" : "shared check-ins", value: "\(checkIns)"))
        }
        if sharedGoals > 0 {
            result.append(.init(label: sharedGoals == 1 ? "goal shared" : "goals shared", value: "\(sharedGoals)"))
        }
        if goalsDoneNow > 0 {
            result.append(.init(label: "done this period", value: "\(goalsDoneNow)"))
        }
        if memberCount > 0 {
            result.append(.init(label: memberCount == 1 ? "member" : "members", value: memberCount.formatted()))
        }
        return result
    }
}
