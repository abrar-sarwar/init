import Foundation
import Testing
@testable import InItCore

@Suite("A person's own words and the target agree")
struct GoalSuggestionTypedWordsTests {
    private let steps = GoalSuggestion(
        id: "steps", title: "Walk 6,000 steps a day", category: .fitness, metric: .quantity(unitLabel: "steps"), cadence: .daily,
        options: [3000, 6000, 8000, 10_000], suggested: 6000
    )
    private let minutes = GoalSuggestion.custom(title: "Practise")

    @Test("An amount in the words with the suggestion's unit becomes the target")
    func adoptsMatchingAmount() {
        let adopted = steps.adopting(words: "Walk 8000 steps a day")
        #expect(adopted.title == "Walk 8000 steps a day")
        #expect(adopted.suggested == 8000)
        #expect(adopted.target(for: adopted.suggested).value == 8000)
        #expect(steps.adopting(words: "Walk 12,500 steps").suggested == 12_500, "thousands separators are read")
        #expect(minutes.adopting(words: "Read for 40 minutes").suggested == 40)
        #expect(minutes.adopting(words: "Meditate 2 hours").suggested == 120)
    }

    @Test("Words without an amount are kept as typed")
    func keepsWordsWithoutAmount() {
        let adopted = steps.adopting(words: "  Walk more  ")
        #expect(adopted.title == "Walk more")
        #expect(adopted.suggested == 6000)
        #expect(steps.adopting(words: "Learn Python in 2026").title == "Learn Python in 2026", "a year is not an amount")
    }

    @Test("An amount in another unit keeps Milo's own title, which states what is tracked")
    func otherUnitKeepsProposalTitle() {
        let adopted = steps.adopting(words: "Walk 5 km a day")
        #expect(adopted.title == "Walk 6,000 steps a day")
        #expect(adopted.suggested == 6000)
    }
}
