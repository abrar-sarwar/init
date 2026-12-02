import Foundation
import InItCore
#if canImport(HealthKit) && os(iOS)
    import HealthKit

    /// Compatibility reader for older step goals. Authorization uses the shared Apple Health provider.
    /// Health data is never used for advertising or shared with sponsors (see docs/SECURITY.md).
    public final class HealthKitStepProvider: ActivityTrackingProviding, @unchecked Sendable {
        private let store = HKHealthStore()
        private let health: HealthKitTrackingProvider

        public init(health: HealthKitTrackingProvider = HealthKitTrackingProvider()) {
            self.health = health
        }

        private var stepType: HKQuantityType {
            HKQuantityType(.stepCount)
        }

        public var access: TrackingAccess {
            get async {
                switch await health.authorization(for: .healthSteps) {
                case .requested: .requested
                case .unavailable: .unavailable
                default: .notRequested
                }
            }
        }

        public func requestAccess() async throws {
            // Step goals need steps only: not distance, workouts or sleep.
            if case let .unavailable(reason) = await health.requestAuthorization(for: .healthSteps) {
                throw TrackingError.readFailed(reason: reason)
            }
        }

        public func stepCount(from start: Date, to end: Date) async throws -> Double {
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            return try await withCheckedThrowingContinuation { continuation in
                // Cumulative sum lets HealthKit de-duplicate overlapping sources (phone + watch).
                let query = HKStatisticsQuery(
                    quantityType: stepType,
                    quantitySamplePredicate: predicate,
                    options: .cumulativeSum
                ) { _, statistics, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let total = statistics?.sumQuantity() {
                        continuation.resume(returning: total.doubleValue(for: .count()))
                    } else {
                        continuation.resume(throwing: TrackingError.readFailed(reason: "No step data was available."))
                    }
                }
                store.execute(query)
            }
        }
    }
#endif
