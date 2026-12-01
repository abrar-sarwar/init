import Foundation
import InItCore

#if os(iOS) && canImport(HealthKit)
    import HealthKit

    // Weight, height and dietary records from Apple Health.
    //
    // These read through the same `HealthKitTrackingProvider` (and so the same `HKHealthStore`) as
    // steps and workouts: there is one Health service in the app. What is separate is the
    // permission. Body measurements and nutrition are each asked for by themselves, from the screen
    // that explains what they are for, and never together with the activity types. Read-only.

    extension HealthKitTrackingProvider {
        func authorizationStatus(reading types: Set<HKObjectType>) async -> TrackingAuthorization {
            guard HKHealthStore.isHealthDataAvailable() else {
                return .unavailable(reason: "Apple Health isn't available on this device.")
            }
            do {
                // Health never says whether read access was granted, only whether it has been asked.
                let status = try await store.statusForAuthorizationRequest(toShare: [], read: types)
                return status == .unnecessary ? .requested : .notDetermined
            } catch {
                return .unavailable(reason: "Couldn't check Apple Health access.")
            }
        }

        func requestAuthorization(reading types: Set<HKObjectType>) async -> TrackingAuthorization {
            await authorizationGate.run {
                let status = await self.authorizationStatus(reading: types)
                guard status.canAsk else { return status }
                do {
                    try await self.store.requestAuthorization(toShare: [], read: types)
                    return .requested
                } catch {
                    return .unavailable(reason: "Couldn't request Apple Health access. You can try again later.")
                }
            }
        }

        func quantitySamples(_ type: HKQuantityType, in interval: DateInterval) async throws -> [HKQuantitySample] {
            let descriptor = HKSampleQueryDescriptor(
                predicates: [.quantitySample(
                    type: type,
                    predicate: HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
                )],
                sortDescriptors: [SortDescriptor(\.startDate)]
            )
            return try await descriptor.result(for: store)
        }

        func latestSample(_ type: HKQuantityType) async throws -> HKQuantitySample? {
            let descriptor = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: type)],
                sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
                limit: 1
            )
            return try await descriptor.result(for: store).first
        }
    }

    /// Body mass and height from Apple Health.
    public struct HealthKitBodyMeasurements: BodyMeasurementReading {
        private let health: HealthKitTrackingProvider

        public init(health: HealthKitTrackingProvider) {
            self.health = health
        }

        static var readTypes: Set<HKObjectType> {
            [HKQuantityType(.bodyMass), HKQuantityType(.height)]
        }

        public func authorization() async -> TrackingAuthorization {
            await health.authorizationStatus(reading: Self.readTypes)
        }

        public func requestAuthorization() async -> TrackingAuthorization {
            await health.requestAuthorization(reading: Self.readTypes)
        }

        public func weights(for user: UserID, in interval: DateInterval, now: Date) async throws -> [WeightMeasurement] {
            guard HKHealthStore.isHealthDataAvailable() else { throw TrackingError.unsupportedSource }
            do {
                return try await health.quantitySamples(HKQuantityType(.bodyMass), in: interval)
                    .filter { $0.startDate <= now }
                    .map { sample in
                        WeightMeasurement(
                            id: StableID.uuid("healthkit.body-mass|\(sample.uuid.uuidString)"),
                            ownerID: user,
                            kilograms: sample.quantity.doubleValue(for: .gramUnit(with: .kilo)),
                            measuredAt: sample.startDate,
                            provenance: .appleHealth(sampleID: sample.uuid.uuidString),
                            createdAt: now
                        )
                    }
            } catch {
                throw TrackingError.readFailed(reason: error.localizedDescription)
            }
        }

        public func latestHeightCentimeters() async throws -> Double? {
            guard HKHealthStore.isHealthDataAvailable() else { throw TrackingError.unsupportedSource }
            do {
                return try await health.latestSample(HKQuantityType(.height))?.quantity.doubleValue(for: .meterUnit(with: .centi))
            } catch {
                throw TrackingError.readFailed(reason: error.localizedDescription)
            }
        }
    }

    /// Dietary energy, protein, carbohydrate, fat and water from Apple Health.
    public struct HealthKitNutrition: NutritionHealthReading {
        private let health: HealthKitTrackingProvider

        public init(health: HealthKitTrackingProvider) {
            self.health = health
        }

        private enum Measure: CaseIterable {
            case energy
            case protein
            case carbohydrate
            case fat
            case water

            var type: HKQuantityType {
                switch self {
                case .energy: HKQuantityType(.dietaryEnergyConsumed)
                case .protein: HKQuantityType(.dietaryProtein)
                case .carbohydrate: HKQuantityType(.dietaryCarbohydrates)
                case .fat: HKQuantityType(.dietaryFatTotal)
                case .water: HKQuantityType(.dietaryWater)
                }
            }

            var unit: HKUnit {
                switch self {
                case .energy: .kilocalorie()
                case .protein, .carbohydrate, .fat: .gram()
                case .water: .literUnit(with: .milli)
                }
            }
        }

        static var readTypes: Set<HKObjectType> {
            Set(Measure.allCases.map(\.type))
        }

        public func authorization() async -> TrackingAuthorization {
            await health.authorizationStatus(reading: Self.readTypes)
        }

        public func requestAuthorization() async -> TrackingAuthorization {
            await health.requestAuthorization(reading: Self.readTypes)
        }

        /// One record per food item. Health stores each nutrient of an item as its own sample, so
        /// samples written by the same app for the same moment are put back together; counting them
        /// separately would list one meal four times.
        public func records(for user: UserID, in interval: DateInterval, now: Date) async throws -> [NutritionEntry] {
            guard HKHealthStore.isHealthDataAvailable() else { throw TrackingError.unsupportedSource }
            struct Item {
                var name: String
                var start: Date
                var values: [Measure: Double] = [:]
            }
            var items: [String: Item] = [:]
            do {
                for measure in Measure.allCases {
                    for sample in try await health.quantitySamples(measure.type, in: interval) where sample.startDate <= now {
                        let source = sample.sourceRevision.source
                        let key = "\(source.bundleIdentifier)|\(Int(sample.startDate.timeIntervalSince1970))"
                        let food = sample.metadata?[HKMetadataKeyFoodType] as? String
                        var item = items[key] ?? Item(name: food ?? source.name, start: sample.startDate)
                        if let food, !food.isEmpty {
                            item.name = food
                        }
                        item.values[measure, default: 0] += sample.quantity.doubleValue(for: measure.unit)
                        items[key] = item
                    }
                }
            } catch {
                throw TrackingError.readFailed(reason: error.localizedDescription)
            }
            let calendar = Calendar.autoupdatingCurrent
            return items.map { key, item in
                let onlyWater = item.values.keys.allSatisfy { $0 == .water }
                return NutritionEntry(
                    id: StableID.uuid("healthkit.nutrition|\(key)"),
                    ownerID: user,
                    name: item.name,
                    meal: onlyWater ? .drink : MealKind.suggested(at: item.start, calendar: calendar),
                    energyKilocalories: item.values[.energy],
                    proteinGrams: item.values[.protein],
                    carbohydrateGrams: item.values[.carbohydrate],
                    fatGrams: item.values[.fat],
                    waterMilliliters: item.values[.water],
                    consumedAt: item.start,
                    provenance: .appleHealth(sampleID: key),
                    createdAt: now
                )
            }
            .sorted { $0.consumedAt < $1.consumedAt }
        }
    }
#endif
