#if os(iOS)
    import HealthKit
    import Testing
    @testable import InItTracking

    @Test("Unified Apple Health authorization reads exactly the four types used by tracking")
    func readTypes() {
        #expect(HealthKitTrackingProvider.readTypes == [
            HKQuantityType(.stepCount),
            HKQuantityType(.distanceWalkingRunning),
            HKObjectType.workoutType(),
            HKCategoryType(.sleepAnalysis),
        ])
    }

    @Test("Nutrition is its own request: three dietary types, none of them in the activity request")
    func nutritionReadTypes() {
        #expect(HealthKitNutritionProvider.readTypes == [
            HKQuantityType(.dietaryEnergyConsumed),
            HKQuantityType(.dietaryProtein),
            HKQuantityType(.dietaryWater),
        ])
        #expect(HealthKitNutritionProvider.readTypes.isDisjoint(with: HealthKitTrackingProvider.readTypes))
    }
#endif

#if os(iOS)
    @Test("Each Health source requests only its own types, so one commitment never asks for the rest of Health")
    func perSourceTypes() {
        #expect(HealthKitTrackingProvider.readTypes(for: .healthSteps) == [HKQuantityType(.stepCount)])
        #expect(HealthKitTrackingProvider.readTypes(for: .healthMindfulMinutes) == [HKCategoryType(.mindfulSession)])
        #expect(HealthKitTrackingProvider.readTypes(for: .healthWorkouts(of: .swimming)) == [HKObjectType.workoutType()])
        #expect(HealthKitTrackingProvider.readTypes(for: .focusTimer) == nil)
        for source in TrackingSource.all where source.permission == .health {
            #expect(HealthKitTrackingProvider.readTypes(for: source.id) != nil, "\(source.id) has no Health type")
        }
    }
#endif
