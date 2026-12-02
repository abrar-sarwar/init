import Foundation
import InItCore

#if os(iOS) && canImport(HealthKit)
    import HealthKit

    /// Reads steps, workouts, walking distance and sleep from Apple Health. Read-only: InIt never
    /// writes to Health. Access is requested together after an explicit user action.
    ///
    /// ⚠️ Needs the HealthKit entitlement and a device with Health data. The simulator has an empty
    /// Health store, so this type is exercised there only for availability and the permission prompt.
    /// See docs/TRACKING.md for what still has to be verified on a real iPhone.
    public final class HealthKitTrackingProvider: AppleHealthAuthorizing, TrackingChangeObserving, @unchecked Sendable {
        /// The one Health store the app uses. Body measurements and nutrition read through it too.
        let store = HKHealthStore()
        let authorizationGate = SerialGate()
        private let calendar: Calendar
        /// How far back the first read goes.
        private let lookbackDays: Int

        public init(calendar: Calendar = .autoupdatingCurrent, lookbackDays: Int = 14) {
            self.calendar = calendar
            self.lookbackDays = lookbackDays
        }

        public var sourceIDs: [TrackingSourceID] {
            [
                .healthSteps,
                .healthWorkouts,
                .healthWorkoutMinutes,
                .healthDistance,
                .healthSleep,
                .healthActiveEnergy,
                .healthExerciseMinutes,
                .healthFlightsClimbed,
                .healthStandHours,
                .healthCyclingDistance,
                .healthSwimmingDistance,
                .healthMindfulMinutes,
                .healthRingMove,
                .healthRingExercise,
                .healthRingStand,
                .healthRingsClosed,
            ]
                + TrackingRegistry.personalInsightSources
                + WorkoutCategory.allCases.map { .healthWorkouts(of: $0) }
        }

        /// Daily-total sources: Health type, unit to read it in, and how the number is stored.
        private static func dailyTotal(for source: TrackingSourceID)
            -> (type: HKQuantityType, unit: HKUnit, event: TrackingUnit, scale: Double)? {
            switch source {
            case .healthSteps: (HKQuantityType(.stepCount), .count(), .steps, 1)
            case .healthDistance: (HKQuantityType(.distanceWalkingRunning), .meter(), .meters, 1)
            case .healthCyclingDistance: (HKQuantityType(.distanceCycling), .meter(), .meters, 1)
            case .healthSwimmingDistance: (HKQuantityType(.distanceSwimming), .meter(), .meters, 1)
            case .healthActiveEnergy: (HKQuantityType(.activeEnergyBurned), .kilocalorie(), .kilocalories, 1)
            case .healthFlightsClimbed: (HKQuantityType(.flightsClimbed), .count(), .count, 1)
            // Health reports exercise time in minutes; events store seconds.
            case .healthExerciseMinutes: (HKQuantityType(.appleExerciseTime), .minute(), .seconds, 60)
            default: nil
            }
        }

        /// Optional personal insights: a daily average of one Health quantity, read in its own unit.
        private static func dailyAverage(for source: TrackingSourceID)
            -> (type: HKQuantityType, unit: HKUnit, event: TrackingUnit)? {
            switch source {
            case .insightRestingHeartRate:
                (HKQuantityType(.restingHeartRate), HKUnit.count().unitDivided(by: .minute()), .beatsPerMinute)
            case .insightHeartRateVariability:
                (HKQuantityType(.heartRateVariabilitySDNN), .secondUnit(with: .milli), .milliseconds)
            case .insightCardioFitness:
                (HKQuantityType(.vo2Max), HKUnit(from: "ml/(kg*min)"), .mlPerKgMin)
            default: nil
            }
        }

        /// How many days an insight needs to read: the last week and the thirty before it.
        private static let insightLookbackDays = PersonalInsights.recentDays + PersonalInsights.baselineDays + 2

        /// The workout kind a `healthkit.workouts.<kind>` source is limited to.
        private static func workoutCategory(of source: TrackingSourceID) -> WorkoutCategory? {
            WorkoutCategory.allCases.first { TrackingSourceID.healthWorkouts(of: $0) == source }
        }

        static func activityTypes(for category: WorkoutCategory) -> [HKWorkoutActivityType] {
            switch category {
            case .running: [.running]
            case .walking: [.walking, .hiking]
            case .cycling: [.cycling]
            case .swimming: [.swimming]
            case .strength: [.traditionalStrengthTraining, .functionalStrengthTraining, .crossTraining]
            case .yoga: [.yoga, .pilates, .flexibility]
            }
        }

        /// Exactly the Health types one source reads, so only those are requested for it.
        static func readTypes(for source: TrackingSourceID) -> Set<HKObjectType>? {
            if let total = dailyTotal(for: source) {
                return [total.type]
            }
            if let average = dailyAverage(for: source) {
                return [average.type]
            }
            switch source {
            case .healthRingMove, .healthRingExercise, .healthRingStand, .healthRingsClosed:
                return [HKObjectType.activitySummaryType()]
            case .healthWorkouts, .healthWorkoutMinutes: return [HKObjectType.workoutType()]
            case .healthSleep: return [HKCategoryType(.sleepAnalysis)]
            case .healthStandHours: return [HKCategoryType(.appleStandHour)]
            case .healthMindfulMinutes: return [HKCategoryType(.mindfulSession)]
            default: return workoutCategory(of: source) == nil ? nil : [HKObjectType.workoutType()]
            }
        }

        public var isFixture: Bool {
            false
        }

        private func sampleType(for source: TrackingSourceID) -> HKSampleType? {
            Self.readTypes(for: source)?.first as? HKSampleType
        }

        public func availability(for source: TrackingSourceID) async -> TrackingAvailability {
            guard Self.readTypes(for: source) != nil else { return .unsupported(reason: "Not a Health source.") }
            return HKHealthStore.isHealthDataAvailable()
                ? .available
                : .unsupported(reason: "Health data isn't available on this device.")
        }

        public func authorization(for source: TrackingSourceID) async -> TrackingAuthorization {
            guard let types = Self.readTypes(for: source), HKHealthStore.isHealthDataAvailable() else {
                return .unavailable(reason: "Health data isn't available on this device.")
            }
            do {
                // Health never tells an app whether *read* access was granted, only whether it has
                // been asked. "Asked" is therefore the most we can honestly report.
                switch try await store.statusForAuthorizationRequest(toShare: [], read: types) {
                case .shouldRequest: return .notDetermined
                case .unnecessary: return .requested
                case .unknown: return .notDetermined
                @unknown default: return .notDetermined
                }
            } catch {
                return .unavailable(reason: error.localizedDescription)
            }
        }

        public func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization {
            // Only what this one commitment needs, never the whole of Health.
            guard let types = Self.readTypes(for: source) else { return .unavailable(reason: "Not a Health source.") }
            return await requestAuthorization(reading: types)
        }

        static var readTypes: Set<HKObjectType> {
            [
                HKQuantityType(.stepCount),
                HKQuantityType(.distanceWalkingRunning),
                HKObjectType.workoutType(),
                HKCategoryType(.sleepAnalysis)
            ]
        }

        /// The Health readings these sources need, and no others: the per-source rules of
        /// `readTypes(for:)`, united. Optional personal insights are never part of a scoped request.
        static func readTypes(for sources: [TrackingSourceID]) -> Set<HKObjectType> {
            sources.filter { !TrackingRegistry.isOptIn($0) }
                .reduce(into: Set<HKObjectType>()) { $0.formUnion(Self.readTypes(for: $1) ?? []) }
        }

        /// Asks only for what `sources` need. No Health source in the list means nothing is asked.
        public func requestHealthAuthorization(for sources: [TrackingSourceID]) async -> TrackingAuthorization {
            let types = Self.readTypes(for: sources)
            guard !types.isEmpty else { return await healthAuthorizationStatus() }
            return await authorizationGate.run {
                guard HKHealthStore.isHealthDataAvailable() else {
                    return .unavailable(reason: "Apple Health isn't available on this device.")
                }
                do {
                    // `.unnecessary` means these readings were already asked about: don't ask again.
                    if try await self.store.statusForAuthorizationRequest(toShare: [], read: types) == .unnecessary {
                        return .requested
                    }
                    try await self.store.requestAuthorization(toShare: [], read: types)
                    return .requested
                } catch {
                    return .unavailable(reason: "Couldn't request Apple Health access. You can try again in Tracking Settings.")
                }
            }
        }

        public func healthAuthorizationStatus() async -> TrackingAuthorization {
            guard HKHealthStore.isHealthDataAvailable() else {
                return .unavailable(reason: "Apple Health isn't available on this device.")
            }
            do {
                let status = try await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes)
                return status == .unnecessary ? .requested : .notDetermined
            } catch {
                return .unavailable(reason: "Couldn't check Apple Health access.")
            }
        }

        public func requestHealthAuthorization() async -> TrackingAuthorization {
            await authorizationGate.run {
                let status = await self.healthAuthorizationStatus()
                guard status.canAsk else { return status }
                do {
                    try await self.store.requestAuthorization(toShare: [], read: Self.readTypes)
                    return .requested
                } catch {
                    return .unavailable(reason: "Couldn't request Apple Health access. You can try again in Tracking Settings.")
                }
            }
        }

        public func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
            guard HKHealthStore.isHealthDataAvailable() else { throw TrackingError.unsupportedSource }
            do {
                if let average = Self.dailyAverage(for: source) {
                    return try await dailyAverages(
                        source: source,
                        type: average.type,
                        unit: average.unit,
                        eventUnit: average.event,
                        anchor: anchor,
                        now: now
                    )
                }
                if let total = Self.dailyTotal(for: source) {
                    return try await dailyTotals(
                        source: source, type: total.type, unit: total.unit, eventUnit: total.event, scale: total.scale,
                        anchor: anchor, now: now
                    )
                }
                switch source {
                case .healthWorkouts, .healthWorkoutMinutes:
                    return try await workouts(source: source, category: nil, anchor: anchor, now: now)
                case .healthRingMove, .healthRingExercise, .healthRingStand, .healthRingsClosed:
                    return try await activityRings(source: source, anchor: anchor, now: now)
                case .healthSleep:
                    return try await sleep(anchor: anchor, now: now)
                case .healthStandHours:
                    return try await standHours(anchor: anchor, now: now)
                case .healthMindfulMinutes:
                    return try await mindfulMinutes(anchor: anchor, now: now)
                default:
                    if let category = Self.workoutCategory(of: source) {
                        return try await workouts(source: source, category: category, anchor: anchor, now: now)
                    }
                    throw TrackingError.unsupportedSource
                }
            } catch let error as TrackingError {
                throw error
            } catch {
                throw TrackingError.readFailed(reason: error.localizedDescription)
            }
        }

        private func windowStart(anchor: TrackingAnchor?, now: Date, lookback: Int? = nil) -> Date {
            let today = calendar.startOfDay(for: now)
            let earliest = calendar.date(byAdding: .day, value: -(lookback ?? lookbackDays), to: today) ?? today
            guard let anchor else { return earliest }
            // Re-read the two days before the last sync: Health backfills (a watch syncing late).
            let overlap = calendar.date(byAdding: .day, value: -2, to: calendar.startOfDay(for: anchor.lastSync)) ?? earliest
            return max(earliest, overlap)
        }

        /// One event per day that has data. A day with no samples produces no event: "no data" is
        /// not "zero steps".
        private func dailyTotals(
            source: TrackingSourceID,
            type: HKQuantityType,
            unit: HKUnit,
            eventUnit: TrackingUnit,
            scale: Double = 1,
            anchor: TrackingAnchor?,
            now: Date
        ) async throws -> TrackingBatch {
            let start = windowStart(anchor: anchor, now: now)
            let predicate = HKQuery.predicateForSamples(withStart: start, end: now)
            let descriptor = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: type, predicate: predicate),
                options: .cumulativeSum,
                anchorDate: calendar.startOfDay(for: now),
                intervalComponents: DateComponents(day: 1)
            )
            let collection = try await descriptor.result(for: store)
            var events: [TrackingEvent] = []
            collection.enumerateStatistics(from: start, to: now) { statistics, _ in
                guard let sum = statistics.sumQuantity() else { return }
                let value = sum.doubleValue(for: unit) * scale
                guard value > 0 else { return }
                let calendar = self.calendar
                let key = TrackingEvent.dayDedupKey(dayStart: statistics.startDate, calendar: calendar)
                events.append(TrackingEvent(
                    id: StableID.uuid("\(source.rawValue)|\(key)"),
                    sourceID: source,
                    dedupKey: key,
                    measurement: value.rounded(),
                    unit: eventUnit,
                    timestamp: TrackingEvent.dayStamp(statistics.startDate, now: now),
                    periodStart: statistics.startDate,
                    periodEnd: statistics.endDate,
                    evidence: .deviceCorroborated
                ))
            }
            return TrackingBatch(events: events, anchor: TrackingAnchor(lastSync: now))
        }

        /// Daily average of a quantity (resting heart rate and similar). A day with no samples has no
        /// event: no data is not zero.
        private func dailyAverages(
            source: TrackingSourceID,
            type: HKQuantityType,
            unit: HKUnit,
            eventUnit: TrackingUnit,
            anchor: TrackingAnchor?,
            now: Date
        ) async throws -> TrackingBatch {
            let start = windowStart(anchor: anchor, now: now, lookback: Self.insightLookbackDays)
            let predicate = HKQuery.predicateForSamples(withStart: start, end: now)
            let descriptor = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: type, predicate: predicate),
                options: .discreteAverage,
                anchorDate: calendar.startOfDay(for: now),
                intervalComponents: DateComponents(day: 1)
            )
            let collection = try await descriptor.result(for: store)
            var events: [TrackingEvent] = []
            collection.enumerateStatistics(from: start, to: now) { statistics, _ in
                guard let average = statistics.averageQuantity() else { return }
                let value = average.doubleValue(for: unit)
                guard value > 0 else { return }
                let calendar = self.calendar
                let key = TrackingEvent.dayDedupKey(dayStart: statistics.startDate, calendar: calendar)
                events.append(TrackingEvent(
                    id: StableID.uuid("\(source.rawValue)|\(key)"),
                    sourceID: source,
                    dedupKey: key,
                    measurement: (value * 10).rounded() / 10,
                    unit: eventUnit,
                    timestamp: TrackingEvent.dayStamp(statistics.startDate, now: now),
                    periodStart: statistics.startDate,
                    periodEnd: statistics.endDate,
                    evidence: .deviceCorroborated
                ))
            }
            return TrackingBatch(events: events, anchor: TrackingAnchor(lastSync: now))
        }

        /// Activity ring progress, one summary per day. A day Health has no summary for yields no
        /// event, and a ring with no goal yields none either.
        private func activityRings(source: TrackingSourceID, anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
            let start = windowStart(anchor: anchor, now: now)
            var calendar = calendar
            calendar.timeZone = self.calendar.timeZone
            let first = calendar.dateComponents([.era, .year, .month, .day], from: start)
            let last = calendar.dateComponents([.era, .year, .month, .day], from: now)
            let predicate = HKQuery.predicate(forActivitySummariesBetweenStart: first, end: last)
            let summaries: [HKActivitySummary] = try await withCheckedThrowingContinuation { continuation in
                let query = HKActivitySummaryQuery(predicate: predicate) { _, result, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: result ?? [])
                    }
                }
                store.execute(query)
            }
            let days: [ActivityRingDay] = summaries.compactMap { summary in
                var components = summary.dateComponents(for: calendar)
                components.calendar = calendar
                guard let day = calendar.date(from: components) else { return nil }
                return ActivityRingDay(
                    day: day,
                    move: ActivityRingProgress(
                        value: summary.activeEnergyBurned.doubleValue(for: .kilocalorie()),
                        goal: summary.activeEnergyBurnedGoal.doubleValue(for: .kilocalorie())
                    ),
                    exercise: ActivityRingProgress(
                        value: summary.appleExerciseTime.doubleValue(for: .minute()),
                        goal: summary.appleExerciseTimeGoal.doubleValue(for: .minute())
                    ),
                    stand: ActivityRingProgress(
                        value: summary.appleStandHours.doubleValue(for: .count()),
                        goal: summary.appleStandHoursGoal.doubleValue(for: .count())
                    )
                )
            }
            let events = ActivityRingEvents.events(from: days, source: source, now: now, calendar: calendar)
            return TrackingBatch(events: events, anchor: TrackingAnchor(lastSync: now))
        }

        /// Anchored query: only workouts added since the stored anchor come back.
        private func workouts(
            source: TrackingSourceID,
            category: WorkoutCategory?,
            anchor: TrackingAnchor?,
            now: Date
        ) async throws -> TrackingBatch {
            let queryAnchor = anchor?.token.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
            let earliest = calendar.date(byAdding: .day, value: -lookbackDays, to: calendar.startOfDay(for: now)) ?? now
            let descriptor = HKAnchoredObjectQueryDescriptor(
                predicates: [.workout(Self.workoutPredicate(since: earliest, category: category))],
                anchor: queryAnchor
            )
            let result = try await descriptor.result(for: store)
            let events = result.addedSamples.filter { $0.endDate <= now && $0.duration > 0 }.map { workout in
                TrackingEvent(
                    id: StableID.uuid("\(source.rawValue)|\(workout.uuid.uuidString)"),
                    sourceID: source,
                    dedupKey: workout.uuid.uuidString,
                    measurement: source == .healthWorkoutMinutes ? workout.duration.rounded() : 1,
                    unit: source == .healthWorkoutMinutes ? .seconds : .count,
                    timestamp: workout.endDate,
                    periodStart: workout.startDate,
                    periodEnd: workout.endDate,
                    evidence: .deviceCorroborated
                )
            }
            let token = try? NSKeyedArchiver.archivedData(withRootObject: result.newAnchor, requiringSecureCoding: true)
            return TrackingBatch(events: events, anchor: TrackingAnchor(lastSync: now, token: token ?? anchor?.token))
        }

        /// Time asleep per night, attributed to the day the sleep ended. Overlapping samples from
        /// several sources (phone and watch) are merged so the same hour is not counted twice.
        private func sleep(anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
            let start = windowStart(anchor: anchor, now: now)
            let descriptor = HKSampleQueryDescriptor(
                predicates: [.categorySample(
                    type: HKCategoryType(.sleepAnalysis),
                    predicate: HKQuery.predicateForSamples(withStart: start, end: now)
                )],
                sortDescriptors: [SortDescriptor(\.startDate)]
            )
            let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
            let samples = try await descriptor.result(for: store).filter { asleep.contains($0.value) }
            // Merge overlapping samples from every source first, then give each resulting stretch of
            // sleep to the day it ended on. Grouping by day first would count an overlap twice when
            // the two samples end on different sides of midnight.
            let episodes = Self
                .merged(samples.filter { $0.endDate > $0.startDate }.map { DateInterval(start: $0.startDate, end: $0.endDate) })
            var byDay: [Date: [DateInterval]] = [:]
            for episode in episodes {
                byDay[calendar.startOfDay(for: episode.end), default: []].append(episode)
            }
            let events = byDay.map { day, intervals -> TrackingEvent in
                let key = TrackingEvent.dayDedupKey("night", dayStart: day, calendar: calendar)
                return TrackingEvent(
                    id: StableID.uuid("\(TrackingSourceID.healthSleep.rawValue)|\(key)"),
                    sourceID: .healthSleep,
                    dedupKey: key,
                    measurement: intervals.reduce(0) { $0 + $1.duration }.rounded(),
                    unit: .seconds,
                    timestamp: TrackingEvent.dayStamp(day, now: now),
                    periodStart: intervals.map(\.start).min() ?? day,
                    periodEnd: intervals.map(\.end).max() ?? day,
                    evidence: .deviceCorroborated
                )
            }
            return TrackingBatch(events: events.sorted { $0.timestamp < $1.timestamp }, anchor: TrackingAnchor(lastSync: now))
        }

        static func workoutPredicate(since start: Date, category: WorkoutCategory?) -> NSPredicate {
            let dates = HKQuery.predicateForSamples(withStart: start, end: nil)
            guard let category else { return dates }
            let kinds = activityTypes(for: category).map { HKQuery.predicateForWorkouts(with: $0) }
            return NSCompoundPredicate(andPredicateWithSubpredicates: [dates, NSCompoundPredicate(orPredicateWithSubpredicates: kinds)])
        }

        /// Whole hours stood, counted per day. Each hour Health marked "stood" is one.
        private func standHours(anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
            let start = windowStart(anchor: anchor, now: now)
            let descriptor = HKSampleQueryDescriptor(
                predicates: [.categorySample(
                    type: HKCategoryType(.appleStandHour),
                    predicate: HKQuery.predicateForSamples(withStart: start, end: now)
                )],
                sortDescriptors: [SortDescriptor(\.startDate)]
            )
            let stood = try await descriptor.result(for: store).filter { $0.value == HKCategoryValueAppleStandHour.stood.rawValue }
            var perDay: [Date: Set<Date>] = [:]
            for sample in stood {
                perDay[calendar.startOfDay(for: sample.startDate), default: []].insert(sample.startDate)
            }
            let events = perDay.map { day, hours in
                dayEvent(source: .healthStandHours, day: day, value: Double(hours.count), unit: .count, now: now)
            }
            return TrackingBatch(events: events.sorted { $0.timestamp < $1.timestamp }, anchor: TrackingAnchor(lastSync: now))
        }

        /// Mindful time per day. Overlapping sessions from several apps are merged, not added.
        private func mindfulMinutes(anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
            let start = windowStart(anchor: anchor, now: now)
            let descriptor = HKSampleQueryDescriptor(
                predicates: [.categorySample(
                    type: HKCategoryType(.mindfulSession),
                    predicate: HKQuery.predicateForSamples(withStart: start, end: now)
                )],
                sortDescriptors: [SortDescriptor(\.startDate)]
            )
            let sessions = try await descriptor.result(for: store)
                .filter { $0.endDate > $0.startDate }
                .map { DateInterval(start: $0.startDate, end: $0.endDate) }
            var perDay: [Date: Double] = [:]
            for session in Self.merged(sessions) {
                perDay[calendar.startOfDay(for: session.end), default: 0] += session.duration
            }
            let events = perDay.map { day, seconds in
                dayEvent(source: .healthMindfulMinutes, day: day, value: seconds.rounded(), unit: .seconds, now: now)
            }
            return TrackingBatch(events: events.sorted { $0.timestamp < $1.timestamp }, anchor: TrackingAnchor(lastSync: now))
        }

        private func dayEvent(source: TrackingSourceID, day: Date, value: Double, unit: TrackingUnit, now: Date) -> TrackingEvent {
            let key = TrackingEvent.dayDedupKey(dayStart: day, calendar: calendar)
            return TrackingEvent(
                id: StableID.uuid("\(source.rawValue)|\(key)"),
                sourceID: source,
                dedupKey: key,
                measurement: value,
                unit: unit,
                timestamp: TrackingEvent.dayStamp(day, now: now),
                periodStart: day,
                periodEnd: calendar.date(byAdding: .day, value: 1, to: day) ?? day,
                evidence: .deviceCorroborated
            )
        }

        /// Overlapping or touching intervals joined into disjoint ones, in time order.
        static func merged(_ intervals: [DateInterval]) -> [DateInterval] {
            var result: [DateInterval] = []
            for interval in intervals.sorted(by: { $0.start < $1.start }) {
                if let last = result.last, interval.start <= last.end {
                    result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
                } else {
                    result.append(interval)
                }
            }
            return result
        }

        /// Observer query: fires while the app is running when Health has new samples.
        /// Background delivery is not enabled; it needs its own entitlement and device verification.
        public func changes(for source: TrackingSourceID) -> AsyncStream<Void> {
            AsyncStream { continuation in
                guard let type = sampleType(for: source), HKHealthStore.isHealthDataAvailable() else {
                    continuation.finish()
                    return
                }
                let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                    if error == nil {
                        continuation.yield()
                    }
                    completion()
                }
                store.execute(query)
                continuation.onTermination = { [store] _ in store.stop(query) }
            }
        }
    }
#endif
