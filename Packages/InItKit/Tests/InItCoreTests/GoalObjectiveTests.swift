import Foundation
import InItCore
import Testing

/// Phase 3 and 4 rules: which names are broad outcomes, what Milo proposes for them, and which new goals look like ones
/// the person already has.
@Suite("Stabilization: objectives and similar goals")
struct GoalObjectiveTests {
    private let me = UserID()
    private let now = Date(timeIntervalSince1970: 1_795_996_800)

    private func goal(
        _ title: String,
        _ metric: GoalMetric = .completion,
        _ value: Double = 1,
        _ cadence: GoalCadence = .daily,
        source: TrackingSourceID? = nil,
        kind: HealthGoalKind? = nil
    ) -> Goal {
        var goal = Goal(
            ownerID: me,
            title: title,
            category: .fitness,
            target: GoalTarget(metric: metric, value: value, cadence: cadence),
            createdAt: now
        )
        if let source {
            goal.tracking = .automaticWhenAuthorized
            goal.trackingSource = source
        }
        goal.healthKind = kind
        return goal
    }

    @Test("Broad outcomes are recognised", arguments: [
        ("Lose weight", GoalObjective.loseWeight),
        ("I want to lose 10 pounds", .loseWeight),
        ("Get healthier", .getHealthier),
        ("Improve cardio", .improveCardio),
        ("Become stronger", .getStronger),
        ("Be more productive", .beMoreProductive),
        ("Improve sleep", .improveSleep),
        ("Quit nicotine", .quitNicotine),
        ("Get fit", .improveFitness),
        ("Improve my fitness", .improveFitness),
    ])
    func recognisesOutcomes(title: String, expected: GoalObjective) {
        #expect(GoalObjective.recognize(title) == expected)
    }

    @Test("Concrete commitments and unrelated goals are not outcomes", arguments: [
        "Walk 8000 steps", "Run 5 km a week", "Sleep 8 hours", "Read 20 pages", "Learn guitar", "Go to the gym 3 times a week", "",
        "Fitness habit 0", "Cardio", "Healthy breakfast", "Productive mornings club",
        // Found by review: a common verb far from a keyword is not an outcome.
        "Buy groceries in bulk", "Bulk-cook meals on Sunday", "Work on my fitness app", "Get my outfit to fit",
        "Become a stronger writer", "Build muscle memory on piano", "Build a cardio playlist", "Get healthy snacks for the kids",
    ])
    func concreteNamesAreNotOutcomes(title: String) {
        #expect(GoalObjective.recognize(title) == nil)
    }

    @Test("Every objective proposes a small handful, none of them saved")
    func recommendationsAreAHandful() {
        for objective in GoalObjective.allCases {
            let recommendations = objective.recommendations(ownerID: me, existing: [], now: now)
            #expect((2 ... 4).contains(recommendations.count), "\(objective)")
            #expect(Set(recommendations.map(\.id)).count == recommendations.count)
            #expect(recommendations.allSatisfy { $0.existing == nil })
        }
    }

    @Test("A weight objective never proposes calorie counting or meal logging")
    func weightAdviceIsBalanced() {
        let titles = GoalObjective.loseWeight.commitments.map { $0.title.lowercased() }
        #expect(!titles.contains { $0.contains("calorie") || $0.contains("log") })
        #expect(GoalObjective.loseWeight.healthKind == .loseWeight)
        #expect(GoalObjective.beMoreProductive.healthKind == nil)
    }

    @Test("An existing step goal is offered instead of a second one")
    func existingCommitmentIsReused() {
        let steps = goal("Walk 8,000 steps every day", .quantity(unitLabel: "steps"), 8000, .daily, source: .healthSteps)
        let recommendations = GoalObjective.loseWeight.recommendations(ownerID: me, existing: [steps], now: now)
        #expect(recommendations.first { $0.id == "objective-walk" }?.existing?.id == steps.id)
        #expect(recommendations.filter { $0.existing != nil }.count == 1)
    }

    @Test("The same commitment under different names is similar")
    func duplicatesAreFound() {
        let existing = goal("Walk 10,000 steps", .quantity(unitLabel: "steps"), 10_000, .daily, source: .healthSteps)
        #expect(GoalSimilarity.isSimilar(goal("Get 10k steps every day", .quantity(unitLabel: "steps"), 10_000), existing))
        #expect(GoalSimilarity.isSimilar(goal("Daily step goal"), existing))
        #expect(GoalSimilarity.isSimilar(goal("Read 10 pages", .quantity(unitLabel: "pages"), 10), goal("Read more")))
        #expect(GoalSimilarity.isSimilar(goal("Lose weight", kind: .loseWeight), goal("Maintain weight", kind: .maintainWeight)))
    }

    @Test("A unit is read through the activity the name names")
    func unitsFollowTheActivity() {
        #expect(!GoalSimilarity.isSimilar(
            goal("Write 1 page a day", .quantity(unitLabel: "pages"), 1),
            goal("Read 10 pages a day", .quantity(unitLabel: "pages"), 10)
        ))
        #expect(!GoalSimilarity.isSimilar(
            goal("Cycle 20 km a week", .quantity(unitLabel: "km"), 20, .weekly),
            goal("Run 10 km a week", .quantity(unitLabel: "km"), 10, .weekly)
        ))
        #expect(GoalSimilarity.isSimilar(
            goal("Walk 5 km a day", .quantity(unitLabel: "km"), 5),
            goal("Walk 10,000 steps a day", .quantity(unitLabel: "steps"), 10_000)
        ))
    }

    @Test("Only a goal measured the same way is offered as covering a commitment")
    func linkingNeedsTheSameMeasure() {
        let dog = goal("Walk the dog")
        let recommendations = GoalObjective.loseWeight.recommendations(ownerID: me, existing: [dog], now: now)
        #expect(recommendations.allSatisfy { $0.existing == nil })
    }

    @Test("Commitments that only share an aim can coexist")
    func distinctGoalsCoexist() {
        let steps = goal("Walk 8,000 steps", .quantity(unitLabel: "steps"), 8000, .daily, source: .healthSteps)
        #expect(!GoalSimilarity.isSimilar(goal("Run 3 times a week", .count(unitLabel: "runs"), 3, .weekly), steps))
        #expect(!GoalSimilarity.isSimilar(goal("Walk 50,000 steps a week", .quantity(unitLabel: "steps"), 50_000, .weekly), steps))
        #expect(!GoalSimilarity.isSimilar(goal("Learn guitar", .duration, 900), goal("Learn Spanish", .duration, 900)))
        var archived = goal("Daily step goal")
        archived.isArchived = true
        #expect(GoalSimilarity.similar(to: steps, among: [archived, steps]).isEmpty)
    }

    @Test("A goal saved before objectives existed still reads, with no link")
    func oldGoalsDecode() throws {
        var old = goal("Walk")
        old.objectiveID = GoalID()
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        #expect(json["objectiveID"] != nil)
        json.removeValue(forKey: "objectiveID")
        let decoded = try JSONDecoder().decode(Goal.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.objectiveID == nil)
        #expect(decoded.title == "Walk")
    }
}
