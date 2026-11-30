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
#endif
