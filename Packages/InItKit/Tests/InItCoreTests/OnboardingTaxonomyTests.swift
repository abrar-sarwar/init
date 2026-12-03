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

    @Test("Going nicotine-free is a streak: no amount, no 'once a day', explained when picked")
    func nicotineStreak() throws {
        let nicotine = try #require(GoalSuggestionCatalog.all.first { $0.id == "nicotine-free" })
        guard case let .streak(intro) = nicotine.style else {
            Issue.record("nicotine-free should be a streak")
            return
        }
        #expect(intro.contains("quit nicotine"))
        #expect(!nicotine.isAdjustable)
        #expect(nicotine.summary(for: 1) == "Every day, as a streak")
        #expect(!nicotine.summary(for: 1).contains("once a day"))
        #expect(!GoalSuggestionCatalog.all.contains { $0.id == "vape-free" || $0.id == "smoke-free" })
    }

    @Test("Screen time asks for a daily limit, and the goal's title carries it")
    func screenTimeLimit() throws {
        let phone = try #require(GoalSuggestionCatalog.all.first { $0.id == "screens" })
        guard case let .limit(question, _, _) = phone.style else {
            Issue.record("screen time should ask for a limit")
            return
        }
        #expect(question == "What screen time are you aiming for?")
        #expect(phone.isAdjustable)
        #expect(phone.summary(for: 3) == "Under 3 hours a day")
        #expect(phone.goalTitle(for: 2) == "Keep screen time under 2 hours")
        #expect(phone.goalTitle(for: 1) == "Keep screen time under 1 hour")
        #expect(phone.matches(goalTitle: "Keep screen time under 4 hours"), "changing the limit edits the same goal")
        #expect(phone.target(for: 3).metric == .completion, "checked in each day: the model counts what is reached, not a ceiling")
    }

    @Test("Every 'stop doing something' commitment is a streak, explained, with no 'once a day'")
    func abstainingIsAStreak() {
        for id in ["nicotine-free", "alcohol-break", "recovery"] {
            guard let suggestion = GoalSuggestionCatalog.all.first(where: { $0.id == id }), case .streak = suggestion.style else {
                Issue.record("\(id) should be a streak")
                continue
            }
            #expect(suggestion.summary(for: 1) == "Every day, as a streak")
        }
        // Cutting back (alcohol-free days a week) stays a count: it is not all-or-nothing.
        #expect(GoalSuggestionCatalog.all.first { $0.id == "alcohol-less" }?.style == .standard)
    }
}
