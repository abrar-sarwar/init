import Foundation
import Testing
@testable import InItCore

@Suite("Onboarding interests and wellness commitments")
struct OnboardingTaxonomyTests {
    @Test("Retired categories are no longer offered in onboarding")
    func retiredNotOffered() {
        let offered = Set(GoalCategory.onboardingOptions)
        for retired in [GoalCategory.finance, .programming, .recovery, .career, .technology] {
            #expect(!offered.contains(retired))
        }
        #expect(!offered.contains(.other))
        // Everything else stays, instead of replacing the taxonomy.
        for kept in [
            GoalCategory.fitness,
            .sports,
            .education,
            .creative,
            .music,
            .reading,
            .hobby,
            .personalProjects,
            .sleep,
            .wellness,
            .habitReduction,
            .relationships
        ] {
            #expect(offered.contains(kept), "\(kept) should still be offered")
        }
    }

    @Test("Retired categories remain valid stored data")
    func retiredStillDecode() throws {
        for raw in ["finance", "programming", "recovery", "career", "technology"] {
            let data = Data("\"\(raw)\"".utf8)
            let category = try JSONDecoder().decode(GoalCategory.self, from: data)
            #expect(category.rawValue == raw)
            #expect(GoalCategory.interestOptions.contains(category), "the rest of the app still lists it")
        }
    }

    @Test("Wellness offers stopping and cutting back, in plain, unshaming words")
    func wellnessCommitments() {
        let wellness = GoalSuggestionCatalog.all.filter { $0.category == .wellness }
        let titles = wellness.map(\.title)
        for expected in [
            "Go vape-free",
            "Go smoke-free",
            "Go nicotine-free",
            "Take a break from alcohol",
            "Drink less alcohol",
            "Cut back on screen time",
            "Build a healthier routine"
        ] {
            #expect(titles.contains(expected), "missing \(expected)")
        }
        let forbidden = ["addict", "quit or", "failure", "weak", "cure", "treat", "guarantee"]
        for title in titles {
            for word in forbidden {
                #expect(!title.lowercased().contains(word), "\(title) contains \(word)")
            }
        }
        // They are private by default: the category is sensitive.
        #expect(GoalCategory.wellness.isSensitiveByDefault)
        #expect(Set(wellness.map(\.id)).count == wellness.count, "no duplicate ids")
    }
}
