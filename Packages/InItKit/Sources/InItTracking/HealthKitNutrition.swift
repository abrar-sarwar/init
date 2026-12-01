import Foundation
import InItCore

#if os(iOS) && canImport(HealthKit)
    import HealthKit

    /// Dietary energy, protein, carbohydrate, fat and water from Apple Health. The one nutrition
    /// reader: the earlier three-type reader was retired in its favour.
    ///
    /// Read-only. Each measure maps to exactly one Health type, and permission can be asked per
    /// measure, so a water goal asks for water and nothing else.
    public struct HealthKitNutrition: NutritionHealthReading {
        private let health: HealthKitTrackingProvider

        public init(health: HealthKitTrackingProvider) {
            self.health = health
        }

        static func type(for measure: NutritionMeasure) -> HKQuantityType {
            switch measure {
            case .energy: HKQuantityType(.dietaryEnergyConsumed)
            case .protein: HKQuantityType(.dietaryProtein)
            case .carbohydrate: HKQuantityType(.dietaryCarbohydrates)
            case .fat: HKQuantityType(.dietaryFatTotal)
            case .water: HKQuantityType(.dietaryWater)
            }
        }

        static func unit(for measure: NutritionMeasure) -> HKUnit {
            switch measure {
            case .energy: .kilocalorie()
            case .protein, .carbohydrate, .fat: .gram()
            case .water: .literUnit(with: .milli)
            }
        }

        /// Exactly the Health types for `measures`, and nothing else.
        static func readTypes(for measures: Set<NutritionMeasure>) -> Set<HKObjectType> {
            Set(measures.map { type(for: $0) })
        }

        /// All five: the nutrition screen's request.
        static var readTypes: Set<HKObjectType> {
            readTypes(for: Set(NutritionMeasure.allCases))
        }

        public func authorization() async -> TrackingAuthorization {
            await authorization(for: Set(NutritionMeasure.allCases))
        }

        public func requestAuthorization() async -> TrackingAuthorization {
            await requestAuthorization(for: Set(NutritionMeasure.allCases))
        }

        public func authorization(for measures: Set<NutritionMeasure>) async -> TrackingAuthorization {
            guard !measures.isEmpty else { return .unavailable(reason: "Nothing to read.") }
            return await health.authorizationStatus(reading: Self.readTypes(for: measures))
        }

        public func requestAuthorization(for measures: Set<NutritionMeasure>) async -> TrackingAuthorization {
            guard !measures.isEmpty else { return .unavailable(reason: "Nothing to read.") }
            return await health.requestAuthorization(reading: Self.readTypes(for: measures))
        }

        public func records(for user: UserID, in interval: DateInterval, now: Date) async throws -> [NutritionEntry] {
            try await records(for: user, measures: Set(NutritionMeasure.allCases), in: interval, now: now)
        }

        /// One record per food item. Health stores each nutrient of an item as its own sample, so
        /// samples written by the same app for the same moment are put back together; counting them
        /// separately would list one meal four times. A sample is used once however many times a
        /// query returns it (its own identifier), and a measure that was not asked for is not read.
        public func records(
            for user: UserID,
            measures: Set<NutritionMeasure>,
            in interval: DateInterval,
            now: Date
        ) async throws -> [NutritionEntry] {
            guard HKHealthStore.isHealthDataAvailable() else { throw TrackingError.unsupportedSource }
            let end = min(interval.end, now)
            guard interval.start < end else { return [] }
            let window = DateInterval(start: interval.start, end: end)
            struct Item {
                var name: String
                var start: Date
                var values: [NutritionMeasure: Double] = [:]
            }
            var items: [String: Item] = [:]
            var seen = Set<UUID>()
            do {
                for measure in NutritionMeasure.allCases where measures.contains(measure) {
                    for sample in try await health.quantitySamples(Self.type(for: measure), in: window) where sample.startDate <= now {
                        guard seen.insert(sample.uuid).inserted else { continue }
                        let value = sample.quantity.doubleValue(for: Self.unit(for: measure))
                        guard value > 0 else { continue }
                        let source = sample.sourceRevision.source
                        let key = "\(source.bundleIdentifier)|\(Int(sample.startDate.timeIntervalSince1970))"
                        let food = sample.metadata?[HKMetadataKeyFoodType] as? String
                        var item = items[key] ?? Item(name: food ?? source.name, start: sample.startDate)
                        if let food, !food.isEmpty {
                            item.name = food
                        }
                        item.values[measure, default: 0] += value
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
