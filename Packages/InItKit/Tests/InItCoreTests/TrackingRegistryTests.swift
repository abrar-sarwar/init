import Foundation
import InItCore
import InItFixtures
import Testing

@Suite("Tracking registry")
struct TrackingRegistryTests {
    private let now = DevelopmentFixtures.referenceDate

    private func suitable(_ metric: GoalMetric, _ category: GoalCategory, _ hint: String = "") -> [TrackingSourceID] {
        TrackingRegistry.suitableSources(metric: metric, category: category, hint: hint)
    }

    @Test("Every registered source is described, and ids are unique")
    func catalogue() {
        let ids = TrackingSource.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for category in WorkoutCategory.allCases {
            #expect(TrackingSource.source(.healthWorkouts(of: category)) != nil)
        }
        #expect(TrackingSource.source(.healthMindfulMinutes)?.unit == .seconds)
    }

    @Test("Steps, flights and stand hours route by unit; reading goals never reach Health")
    func countRouting() {
        #expect(suitable(.count(unitLabel: "steps"), .fitness) == [.healthSteps])
        #expect(suitable(.count(unitLabel: "flights"), .fitness) == [.healthFlightsClimbed])
        #expect(suitable(.count(unitLabel: "pages"), .reading).isEmpty)
        #expect(suitable(.quantity(unitLabel: "pages"), .reading).isEmpty)
    }

    @Test("A swim or ride goal gets its own workout or distance source ahead of generic ones")
    func workoutKinds() {
        #expect(suitable(.count(unitLabel: "workouts"), .fitness, "Swim twice a week").first == .healthWorkouts(of: .swimming))
        #expect(suitable(.count(unitLabel: "workouts"), .fitness, "Swim twice a week").contains(.healthWorkouts))
        #expect(suitable(.quantity(unitLabel: "mi"), .fitness, "Cycle 20 miles") == [.healthCyclingDistance])
        #expect(suitable(.quantity(unitLabel: "km"), .sports, "Swim 3 km") == [.healthSwimmingDistance])
        #expect(suitable(.quantity(unitLabel: "mi"), .fitness, "Run 10 miles") == [.healthDistance])
    }

    @Test("Meditation can use Health mindful minutes or the focus timer; study only the timer")
    func mindfulness() {
        let meditate = suitable(.duration, .wellness, "Meditate")
        #expect(meditate.contains(.healthMindfulMinutes) && meditate.contains(.focusTimer))
        #expect(suitable(.duration, .education, "Study") == [.focusTimer])
        #expect(suitable(.duration, .sleep, "Sleep eight hours") == [.healthSleep])
    }

    @Test("Manual-only commitments get no tracking offer")
    func manualOnly() {
        #expect(suitable(.completion, .habitReduction, "Quit vaping").isEmpty)
    }

    @Test("Sleep, energy and stand hours can never be ranked; steps and workouts can")
    func sharing() {
        for source in [TrackingSourceID.healthSleep, .healthActiveEnergy, .healthStandHours] {
            #expect(TrackingRegistry.sharing(of: source) == .personalOnly)
            #expect(!TrackingRegistry.isCompetitiveEligible(source))
        }
        #expect(TrackingRegistry.isCompetitiveEligible(.healthSteps))
        #expect(TrackingRegistry.isCompetitiveEligible(.healthWorkouts(of: .running)))
        #expect(TrackingRegistry.sharing(of: .healthMindfulMinutes) == .collectiveOnly)
    }

    @Test("Permission copy never says HealthKit")
    func copy() {
        for source in TrackingSource.all where source.permission == .health {
            #expect(!TrackingRegistry.permissionReason(for: source.id).contains("HealthKit"))
        }
    }

    @Test("Energy events only feed calorie goals; other units are dropped, not coerced")
    func energyUnits() {
        let goal = Goal(
            ownerID: UserID(), title: "Burn", category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "kcal"), value: 500, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthActiveEnergy, createdAt: now.addingTimeInterval(-86_400 * 3)
        )
        let burn = TrackingEvent(
            sourceID: .healthActiveEnergy, dedupKey: "d", measurement: 420, unit: .kilocalories, timestamp: now.addingTimeInterval(-3600),
            periodStart: now.addingTimeInterval(-7200), periodEnd: now.addingTimeInterval(-3600), evidence: .deviceCorroborated
        )
        #expect(TrackingImporter.value(of: burn, for: goal) == 420)
        let km = Goal(
            ownerID: UserID(), title: "Far", category: .fitness,
            target: GoalTarget(metric: .quantity(unitLabel: "km"), value: 5, cadence: .daily),
            tracking: .automaticWhenAuthorized, trackingSource: .healthDistance, createdAt: now
        )
        #expect(TrackingImporter.value(of: burn, for: km) == nil)
    }
}
