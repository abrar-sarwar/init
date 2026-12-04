import Foundation

/// Whether a new commitment is effectively one the person already has ("Walk 10,000 steps" and "Daily step goal").
///
/// Deliberately conservative and rule-based. It only ever *warns*: the person can always create the goal anyway, and
/// nothing is merged or changed. Commitments that merely serve the same aim (a daily step goal and a weekly running goal)
/// are not similar: what is measured differs.
public enum GoalSimilarity {
    /// Active goals that look like the same commitment as `candidate`, most alike first.
    public static func similar(to candidate: Goal, among goals: [Goal]) -> [Goal] {
        goals.filter { !$0.isArchived && $0.id != candidate.id && isSimilar(candidate, $0) }
    }

    /// Two commitments ask for the same thing, at the same rhythm.
    public static func isSimilar(_ a: Goal, _ b: Goal) -> Bool {
        if let kindA = a.healthKind, let kindB = b.healthKind {
            // Two weight plans at once never make sense; other kinds compare like any goal.
            if kindA.isWeightManagement, kindB.isWeightManagement {
                return true
            }
        }
        guard rhythm(a.target.cadence) == rhythm(b.target.cadence) else { return false }
        if let conceptA = concept(of: a), let conceptB = concept(of: b) {
            return conceptA == conceptB
        }
        // No recognisable measure on at least one side: only near-identical names count.
        let wordsA = words(a.title), wordsB = words(b.title)
        guard wordsA.count >= 2, wordsB.count >= 2 else { return !wordsA.isEmpty && wordsA == wordsB }
        let overlap = Double(wordsA.intersection(wordsB).count) / Double(wordsA.union(wordsB).count)
        return overlap >= 0.75
    }

    /// What a goal measures, in one word: from its automatic source, then its unit, then its name.
    static func concept(of goal: Goal) -> String? {
        if goal.tracking == .automaticWhenAuthorized, let source = goal.trackingSource, let concept = sourceConcepts[source] {
            return concept
        }
        if let unit = goal.target.metric.unitLabelIfAny, let concept = concept(forWord: unit.lowercased()) {
            return concept
        }
        for word in goal.title.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init) {
            if let concept = concept(forWord: word) {
                return concept
            }
        }
        return nil
    }

    private static func rhythm(_ cadence: GoalCadence) -> String {
        switch cadence {
        case .daily: "daily"
        case .weekly: "weekly"
        case .monthly: "monthly"
        case .total: "total"
        }
    }

    private static func concept(forWord word: String) -> String? {
        conceptWords.first { $0.words.contains(word) }?.concept
    }

    private static let sourceConcepts: [TrackingSourceID: String] = [
        .healthSteps: "steps",
        .healthSleep: "sleep",
        .healthMindfulMinutes: "mindfulness",
    ]

    /// A word maps to what it measures. "Gym" and "lift" are both strength work; "run" is not "steps".
    private static let conceptWords: [(concept: String, words: Set<String>)] = [
        ("steps", ["step", "steps", "walk", "walks", "walking"]),
        ("running", ["run", "runs", "running", "jog", "jogging", "km", "miles", "mile"]),
        ("strength", ["gym", "lift", "lifting", "strength", "weights", "weightlifting"]),
        ("sleep", ["sleep", "sleeping", "bedtime"]),
        ("reading", ["read", "reading", "book", "books", "pages", "page", "chapters", "chapter"]),
        ("water", ["water", "glasses", "glass", "hydrate", "hydration"]),
        ("mindfulness", ["meditate", "meditation", "mindful", "mindfulness"]),
        ("nicotine", ["nicotine", "smoking", "smoke", "vape", "vaping", "cigarettes"]),
        ("screen", ["screen", "phone"]),
    ]

    private static let fillerWords: Set<String> = [
        "a", "an", "the", "my", "to", "and", "of", "for", "every", "each", "day", "days", "daily", "per", "week",
        "weekly", "month", "monthly", "goal", "more", "i", "get", "do", "go", "at", "least", "times", "in",
    ]

    static func words(_ title: String) -> Set<String> {
        Set(title.lowercased().split { !$0.isLetter }.map(String.init).filter { !fillerWords.contains($0) })
    }
}

extension GoalMetric {
    /// The unit a count or quantity goal is measured in; `nil` for time and done/not-done goals.
    var unitLabelIfAny: String? {
        switch self {
        case let .count(unit), let .quantity(unit): unit
        case .duration, .completion: nil
        }
    }
}
