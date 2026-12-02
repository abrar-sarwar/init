#if os(iOS)
    import HealthKit
    import InItCore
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

    @Test("A scoped Health request is the union of the per-source rules: nothing for none, no sleep unless named")
    func scopedRequestMatchesPerSourceRules() {
        #expect(HealthKitTrackingProvider.readTypes(for: [TrackingSourceID]()).isEmpty)
        #expect(HealthKitTrackingProvider.readTypes(for: [.healthWorkouts, .healthWorkoutMinutes]) == [HKObjectType.workoutType()])
        #expect(HealthKitTrackingProvider.readTypes(for: [.healthSteps, .healthMindfulMinutes])
            == [HKQuantityType(.stepCount), HKCategoryType(.mindfulSession)])
        #expect(!HealthKitTrackingProvider.readTypes(for: [.healthSteps, .healthWorkouts]).contains(HKCategoryType(.sleepAnalysis)))
        #expect(HealthKitTrackingProvider.readTypes(for: [.healthSteps, .healthSleep]).contains(HKCategoryType(.sleepAnalysis)))
        // The registry's onboarding rule feeds it: an opted-in sleep row is the only thing added.
        let asked = TrackingRegistry.onboardingHealthRequest(commitmentSources: [.healthSteps], includeSleep: true)
        #expect(HealthKitTrackingProvider.readTypes(for: asked) == [HKQuantityType(.stepCount), HKCategoryType(.sleepAnalysis)])
        // Optional personal insights are never part of a scoped request, even when named.
        #expect(HealthKitTrackingProvider.readTypes(for: TrackingRegistry.personalInsightSources).isEmpty)
        // Nothing optional, derived or nutritional is in the unscoped set either.
        #expect(HealthKitTrackingProvider.readTypes.isDisjoint(with: HealthKitNutrition.readTypes))
        for source in [TrackingSourceID.healthActiveEnergy, .healthStandHours, .healthRingsClosed] {
            let types = HealthKitTrackingProvider.readTypes(for: source) ?? []
            #expect(types.isDisjoint(with: HealthKitTrackingProvider.readTypes), "\(source)")
        }
    }

    @Test("Nutrition is one reader with five dietary types, none of them in the activity request")
    func nutritionReadTypes() {
        #expect(HealthKitNutrition.readTypes == [
            HKQuantityType(.dietaryEnergyConsumed),
            HKQuantityType(.dietaryProtein),
            HKQuantityType(.dietaryCarbohydrates),
            HKQuantityType(.dietaryFatTotal),
            HKQuantityType(.dietaryWater),
        ])
        #expect(HealthKitNutrition.readTypes.isDisjoint(with: HealthKitTrackingProvider.readTypes))
    }

    @Test("A goal about one nutrient asks for that nutrient's type and no other")
    func nutritionPerMeasure() {
        #expect(HealthKitNutrition.readTypes(for: [.water]) == [HKQuantityType(.dietaryWater)])
        #expect(HealthKitNutrition.readTypes(for: [.protein]) == [HKQuantityType(.dietaryProtein)])
        #expect(HealthKitNutrition.readTypes(for: [.protein, .water]) == [HKQuantityType(.dietaryProtein), HKQuantityType(.dietaryWater)])
        #expect(HealthKitNutrition.readTypes(for: []).isEmpty)
        for measure in NutritionMeasure.allCases {
            #expect(HealthKitNutrition.readTypes(for: [measure]).count == 1, "\(measure)")
            #expect(HealthKitNutrition.readTypes.isSuperset(of: HealthKitNutrition.readTypes(for: [measure])))
        }
        #expect(HealthKitNutrition.unit(for: .water) == .literUnit(with: .milli))
        #expect(HealthKitNutrition.unit(for: .energy) == .kilocalorie())
    }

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

    @Test("Activity rings read the activity summary, and each personal insight reads exactly one quantity")
    func ringsAndInsightTypes() {
        for source in [TrackingSourceID.healthRingMove, .healthRingExercise, .healthRingStand, .healthRingsClosed] {
            #expect(HealthKitTrackingProvider.readTypes(for: source) == [HKObjectType.activitySummaryType()], "\(source)")
        }
        #expect(HealthKitTrackingProvider.readTypes(for: .insightRestingHeartRate) == [HKQuantityType(.restingHeartRate)])
        #expect(HealthKitTrackingProvider.readTypes(for: .insightHeartRateVariability) == [HKQuantityType(.heartRateVariabilitySDNN)])
        #expect(HealthKitTrackingProvider.readTypes(for: .insightCardioFitness) == [HKQuantityType(.vo2Max)])
        // No respiratory-rate type is read anywhere.
        let everything = TrackingSource.all.compactMap { HealthKitTrackingProvider.readTypes(for: $0.id) }
            .reduce(into: Set<HKObjectType>()) { $0.formUnion($1) }
        #expect(!everything.contains(HKQuantityType(.respiratoryRate)))
    }

    @Test("Every registered Health source is handled by the provider, and every optional one is opt-in")
    func providerCoversRegistry() {
        let provider = HealthKitTrackingProvider()
        let handled = Set(provider.sourceIDs)
        for source in TrackingSource.all where source.permission == .health {
            #expect(handled.contains(source.id), "\(source.id) is registered but not read")
        }
        for source in TrackingRegistry.personalInsightSources {
            #expect(TrackingRegistry.isOptIn(source) && TrackingRegistry.onboardingHealthRequest(
                commitmentSources: [source],
                includeSleep: false
            ).isEmpty)
        }
    }

    @Test("Overlapping sleep from two devices is merged, never added twice")
    func mergedIntervals() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let merged = HealthKitTrackingProvider.merged([
            DateInterval(start: start, duration: 6 * 3600),
            DateInterval(start: start.addingTimeInterval(3600), duration: 6 * 3600),
            DateInterval(start: start.addingTimeInterval(20 * 3600), duration: 3600),
        ])
        #expect(merged.count == 2 && merged[0].duration == 7 * 3600)
    }
#endif
