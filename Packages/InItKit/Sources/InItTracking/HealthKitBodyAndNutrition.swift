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
#endif
