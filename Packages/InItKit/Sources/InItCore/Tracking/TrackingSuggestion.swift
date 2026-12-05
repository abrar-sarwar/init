import Foundation

/// How InIt suggests a new goal is tracked, from what it measures and its own words.
///
/// - A reading Apple Health has (steps, distance, workouts, sleep) suggests Apple Health. It is only
///   switched on by itself when Health is already connected; otherwise it is offered.
/// - Focused time ("Study 45 minutes", "Deep work 2 hours") suggests the in-app focus timer.
/// - Everything else (reading pages, practising, a yes/no habit) is checked in by hand.
///
/// Pure and deterministic: the editor asks here instead of deciding on its own, and a person's own
/// choice always wins over the suggestion.
public enum TrackingSuggestion: Sendable, Hashable {
    case appleHealth(TrackingSourceID)
    case focusTimer
    case manual

    public static func suggested(metric: GoalMetric, category: GoalCategory, title: String) -> TrackingSuggestion {
        suggested(among: TrackingRegistry.suitableSources(metric: metric, category: category, hint: title), title: title)
    }

    /// The suggestion among sources a caller already found suitable, so both agree on which one is meant.
    public static func suggested(among suitable: [TrackingSourceID], title: String) -> TrackingSuggestion {
        if let health = suitable.first(where: { TrackingSource.source($0)?.permission == .health }) {
            return .appleHealth(health)
        }
        if suitable.contains(.focusTimer), readsLikeFocus(title) {
            return .focusTimer
        }
        return .manual
    }

    /// Words for time spent concentrating. Reading, practising an instrument or meditating are not in
    /// the list: they are counted another way (pages, check-ins, mindful minutes).
    static let focusWords = ["focus", "deep work", "study", "studying", "pomodoro", "homework", "concentrat", "revise", "revision"]

    /// The goal's name is about focused time.
    public static func readsLikeFocus(_ title: String) -> Bool {
        let text = title.lowercased()
        return focusWords.contains { text.contains($0) }
    }
}
