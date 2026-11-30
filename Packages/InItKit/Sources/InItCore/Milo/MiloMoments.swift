import Foundation

// What Milo says on Today, and how he reacts when progress is recorded.
//
// Both are chosen from the person's real state by plain rules: no model call, no invented
// numbers, and nothing that reads as a judgement. Missing a day is met with an offer to adjust,
// never with disappointment.

/// The facts Milo's Today line is chosen from.
public struct TodayMoment: Sendable, Hashable {
    /// Goals that have something due in their current period.
    public var commitments: Int
    /// How many of those are done.
    public var completed: Int
    /// The hour of the day, 0...23, in the person's calendar.
    public var hour: Int
    /// Daily commitments still open, which matter late in the day.
    public var openDaily: Int

    public init(commitments: Int, completed: Int, hour: Int, openDaily: Int = 0) {
        self.commitments = max(0, commitments)
        self.completed = min(max(0, completed), max(0, commitments))
        self.hour = hour
        self.openDaily = max(0, openDaily)
    }

    public var isMorning: Bool {
        (5 ..< 12).contains(hour)
    }

    /// Late enough that today's daily commitments probably won't happen.
    public var isWindingDown: Bool {
        hour >= 21 || hour < 4
    }
}

public enum MiloMoments {
    public static let noGoals = "Something good starts here."
    public static let morning = "Ready for a little progress?"
    public static let notStarted = "One small step is enough to get started."
    public static let underway = "Look at us making progress!"
    public static let allDone = "You did what you came here to do."
    public static let missed = "Tomorrow is another chance. We can adjust the plan if you want."

    /// Milo's line and expression for the Today screen.
    public static func today(_ moment: TodayMoment) -> MiloReaction {
        guard moment.commitments > 0 else {
            return MiloReaction(line: noGoals, cue: .curious)
        }
        if moment.completed >= moment.commitments {
            return MiloReaction(line: allDone, cue: .proud)
        }
        // Late in the day with daily commitments still open: no pressure, just an open door.
        if moment.isWindingDown, moment.openDaily > 0 {
            return MiloReaction(line: missed, cue: .relaxed)
        }
        if moment.completed > 0 {
            return MiloReaction(line: underway, cue: .excited)
        }
        if moment.isMorning {
            return MiloReaction(line: morning, cue: .happy)
        }
        return MiloReaction(line: notStarted, cue: .encouraging)
    }

    /// What recording progress changed, measured rather than assumed.
    public struct CheckInOutcome: Sendable, Hashable {
        /// This is the first progress the person has ever recorded.
        public var isFirstEver: Bool
        /// The goal's current period went from open to done with this entry.
        public var completedGoal: Bool
        /// Every commitment is now done.
        public var completedEverything: Bool
        public var goalTitle: String

        public init(isFirstEver: Bool, completedGoal: Bool, completedEverything: Bool, goalTitle: String) {
            self.isFirstEver = isFirstEver
            self.completedGoal = completedGoal
            self.completedEverything = completedEverything
            self.goalTitle = goalTitle
        }
    }

    /// Milo's reaction to a check-in. Sized to the moment: confetti is for finishing something,
    /// a small hop is for everything else. Never a full-screen interruption.
    public static func checkIn(_ outcome: CheckInOutcome) -> MiloReaction {
        if outcome.isFirstEver {
            return MiloReaction(line: "Look at that. We started!", cue: .celebrating, haptic: .success, flourish: .confetti)
        }
        if outcome.completedEverything {
            return MiloReaction(line: allDone, cue: .celebrating, haptic: .success, flourish: .confetti)
        }
        if outcome.completedGoal {
            return MiloReaction(line: "That one's done. Nice work.", cue: .celebrating, haptic: .success, flourish: .confetti)
        }
        return MiloReaction(line: "Every bit counts.", cue: .happy, haptic: .light, flourish: .hop)
    }

    /// Milo's word on a single goal, from its own progress. Encouraging at every stage, including none.
    public static func goal(_ snapshot: ProgressSnapshot) -> MiloReaction {
        if snapshot.isComplete {
            return MiloReaction(line: "Done for this period. Enjoy that.", cue: .proud)
        }
        if let streak = snapshot.currentStreak, streak >= 3 {
            return MiloReaction(line: "\(streak) in a row. Easy days count too.", cue: .happy)
        }
        if snapshot.completionFraction >= 0.5 {
            return MiloReaction(line: "More than halfway. A little more gets you there.", cue: .encouraging)
        }
        if snapshot.entryCount > 0 {
            return MiloReaction(line: "You're on your way. Keep it small and doable.", cue: .happy)
        }
        return MiloReaction(line: "Start with something small. It counts.", cue: .encouraging)
    }

    /// Guidance while shaping a goal. Rotates by how much has been filled in, never nags.
    public static func goalEditor(hasTitle: Bool, isEditing: Bool) -> MiloReaction {
        if isEditing {
            return MiloReaction(line: "Change whatever stopped fitting. Your history stays.", cue: .relaxed)
        }
        return hasTitle
            ? MiloReaction(line: "You can always adjust this later.", cue: .happy)
            : MiloReaction(line: "Start with something you can realistically keep doing.", cue: .encouraging)
    }

    /// One line about a circle's day, built from counts the viewer is allowed to see.
    /// Returns `nil` when there is nothing true to say.
    public static func circleLine(name: String, completedToday: Int) -> String? {
        guard completedToday > 0 else { return nil }
        return "\(name) completed \(completedToday) \(completedToday == 1 ? "commitment" : "commitments") today."
    }
}
