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
