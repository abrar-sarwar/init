import Foundation
import InItCore

#if os(iOS) && canImport(HealthKit)
    import HealthKit

    /// Reads dietary energy, protein and water from Apple Health. Read-only, and behind its own
    /// permission: these types are never part of the activity request, so nobody is asked about
    /// nutrition unless they chose to import it.
    ///
    /// ⚠️ Not verified on a real iPhone. The simulator's Health store is empty, so only availability
    /// and the permission request can be exercised there. See docs/TRACKING.md.
    public final class HealthKitNutritionProvider: NutritionHealthReading, @unchecked Sendable {
        private let store = HKHealthStore()
        private let calendar: Calendar

        public init(calendar: Calendar = .autoupdatingCurrent) {
            self.calendar = calendar
        }

        /// The three dietary types, and nothing else.
        static var readTypes: Set<HKObjectType> {
            [HKQuantityType(.dietaryEnergyConsumed), HKQuantityType(.dietaryProtein), HKQuantityType(.dietaryWater)]
        }

        public func authorization() async -> TrackingAuthorization {
            guard HKHealthStore.isHealthDataAvailable() else {
                return .unavailable(reason: "Apple Health isn't available on this device.")
            }
            do {
                // Health never says whether read access was granted, only whether it has been asked.
                let status = try await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes)
                return status == .unnecessary ? .requested : .notDetermined
            } catch {
                return .unavailable(reason: "Couldn't check Apple Health access.")
            }
        }

        public func requestAuthorization() async -> TrackingAuthorization {
            let status = await authorization()
            guard status.canAsk else { return status }
            do {
                try await store.requestAuthorization(toShare: [], read: Self.readTypes)
                return .requested
            } catch {
                return .unavailable(reason: "Couldn't request Apple Health access.")
            }
        }

        /// One record per Health sample, each carrying the single measure that sample holds. The
        /// sample's own identifier is kept, so importing the same day twice adds nothing.
        public func records(for user: UserID, in interval: DateInterval, now: Date) async throws -> [NutritionEntry] {
            guard HKHealthStore.isHealthDataAvailable() else { throw TrackingError.unsupportedSource }
            let end = min(interval.end, now)
            guard interval.start < end else { return [] }
            let kinds: [(HKQuantityTypeIdentifier, HKUnit, String)] = [
                (.dietaryEnergyConsumed, .kilocalorie(), "Dietary energy"),
                (.dietaryProtein, .gram(), "Protein"),
                (.dietaryWater, .literUnit(with: .milli), "Water"),
            ]
            var result: [NutritionEntry] = []
            do {
                for (identifier, unit, label) in kinds {
                    let descriptor = HKSampleQueryDescriptor(
                        predicates: [.quantitySample(
                            type: HKQuantityType(identifier),
                            predicate: HKQuery.predicateForSamples(withStart: interval.start, end: end)
                        )],
                        sortDescriptors: [SortDescriptor(\.startDate)]
                    )
                    for sample in try await descriptor.result(for: store) {
                        let value = sample.quantity.doubleValue(for: unit)
                        guard value > 0 else { continue }
                        let food = sample.metadata?[HKMetadataKeyFoodType] as? String
                        result.append(NutritionEntry(
                            ownerID: user,
                            name: food ?? label,
                            meal: identifier == .dietaryWater ? .drink : MealKind.suggested(at: sample.startDate, calendar: calendar),
                            energyKilocalories: identifier == .dietaryEnergyConsumed ? value.rounded() : nil,
                            proteinGrams: identifier == .dietaryProtein ? (value * 10).rounded() / 10 : nil,
                            waterMilliliters: identifier == .dietaryWater ? value.rounded() : nil,
                            consumedAt: sample.startDate,
                            provenance: .appleHealth(sampleID: sample.uuid.uuidString),
                            createdAt: now
                        ))
                    }
                }
            } catch {
                throw TrackingError.readFailed(reason: error.localizedDescription)
            }
            return result
        }
    }
#endif
