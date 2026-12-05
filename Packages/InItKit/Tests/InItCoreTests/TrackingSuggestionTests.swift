import Foundation
import Testing
@testable import InItCore

@Suite("How a new goal is suggested to be tracked")
struct TrackingSuggestionTests {
    @Test("Steps suggest Apple Health, reading suggests check-ins by hand, focused time suggests the focus timer")
    func suggestions() {
        #expect(TrackingSuggestion.suggested(metric: .quantity(unitLabel: "steps"), category: .fitness, title: "Walk 10,000 steps")
            == .appleHealth(.healthSteps))
        #expect(TrackingSuggestion.suggested(metric: .count(unitLabel: "pages"), category: .reading, title: "Read 20 pages") == .manual)
        #expect(
            TrackingSuggestion.suggested(metric: .duration, category: .reading, title: "Read 30 minutes") == .manual,
            "reading for a time is still read, not a focus session"
        )
        #expect(TrackingSuggestion.suggested(metric: .duration, category: .education, title: "Study 45 minutes") == .focusTimer)
        #expect(TrackingSuggestion.suggested(metric: .duration, category: .personalProjects, title: "Deep work 2 hours") == .focusTimer)
        #expect(
            TrackingSuggestion.suggested(metric: .completion, category: .other, title: "Focus") == .manual,
            "a yes/no goal has no time for a timer to count"
        )
        #expect(
            TrackingSuggestion.suggested(metric: .duration, category: .sleep, title: "Focus on sleep 8 hours")
                == .appleHealth(.healthSleep),
            "Apple Health's reading wins where there is one"
        )
    }
}
