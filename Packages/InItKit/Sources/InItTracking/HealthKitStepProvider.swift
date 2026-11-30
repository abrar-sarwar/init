import Foundation
import InItCore
#if canImport(HealthKit) && os(iOS)
    import HealthKit

    /// Step counts from Apple Health. Reads only `stepCount`, only after the user asks for it.
    /// Health data is never used for advertising or shared with sponsors (see docs/SECURITY.md).
    public final class HealthKitStepProvider: ActivityTrackingProviding, @unchecked Sendable {
        private let store = HKHealthStore()
        private let defaults: UserDefaults
        private static let requestedKey = "tracking.health.steps.requested"

        public init(defaults: UserDefaults = .standard) {
            self.defaults = defaults
        }

        private var stepType: HKQuantityType {
            HKQuantityType(.stepCount)
        }

        public var access: TrackingAccess {
            get async {
                guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
                return defaults.bool(forKey: Self.requestedKey) ? .requested : .notRequested
            }
        }

        public func requestAccess() async throws {
            guard HKHealthStore.isHealthDataAvailable() else { return }
            try await store.requestAuthorization(toShare: [], read: [stepType])
            defaults.set(true, forKey: Self.requestedKey)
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
                    if let error, (error as? HKError)?.code != .errorNoData {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: statistics?.sumQuantity()?.doubleValue(for: .count()) ?? 0)
                    }
                }
                store.execute(query)
            }
        }
    }
#endif
