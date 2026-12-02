import Foundation
import InItCore

/// In-memory tracking store for previews and tests.
public actor InMemoryTrackingStore: TrackingStore {
    private var data = TrackingStoreData()

    public init() {}

    public func events(source: TrackingSourceID) async -> [TrackingEvent] {
        data.events.filter { $0.sourceID == source }
    }

    public func upsert(_ events: [TrackingEvent]) async -> [TrackingEvent] {
        data.upsert(events)
    }

    public func recordSync(
        events: [TrackingEvent], anchor: TrackingAnchor?, anchorKey: TrackingSourceID, at date: Date, for source: TrackingSourceID
    ) async -> [TrackingEvent] {
        data.recordSync(events: events, anchor: anchor, anchorKey: anchorKey, at: date, for: source)
    }

    public func anchor(for source: TrackingSourceID) async -> TrackingAnchor? {
        data.anchors[source.rawValue]
    }

    public func setAnchor(_ anchor: TrackingAnchor?, for source: TrackingSourceID) async {
        data.anchors[source.rawValue] = anchor
    }

    public func gymSettings() async -> GymSettings {
        data.gym
    }

    public func saveGymSettings(_ settings: GymSettings) async {
        data.setGym(settings)
    }

    public func visits() async -> [RegionVisit] {
        data.visits
    }

    public func recordArrival(locationID: UUID, at date: Date) async {
        data.recordArrival(locationID: locationID, at: date)
    }

    public func recordDeparture(locationID: UUID, at date: Date) async {
        data.recordDeparture(locationID: locationID, at: date)
    }

    public func closeUncertainVisit(locationID: UUID) async {
        data.closeUncertainVisit(locationID: locationID)
    }

    public func focusSessions(goalID: GoalID?) async -> [FocusSession] {
        data.focusSessions.filter { goalID == nil || $0.goalID == goalID }.sorted { $0.endedAt > $1.endedAt }
    }

    public func append(_ session: FocusSession) async {
        data.upsert(session)
    }

    public func usesSampleData() async -> Bool {
        data.usesSampleData
    }

    public func setUsesSampleData(_ value: Bool) async {
        data.usesSampleData = value
    }

    public func isSourceEnabled(_ source: TrackingSourceID) async -> Bool {
        data.isSourceEnabled(source)
    }

    public func setSource(_ source: TrackingSourceID, enabled: Bool) async {
        data.sourceSwitches[source.rawValue] = enabled
    }

    public func lastSuccessfulSync(for source: TrackingSourceID) async -> Date? {
        data.lastSuccessfulSync[source.rawValue]
    }

    public func recordSuccessfulSync(_ date: Date, for source: TrackingSourceID) async {
        data.lastSuccessfulSync[source.rawValue] = date
    }
}

/// ⚠️ SAMPLE DATA ⚠️ Deterministic, made-up health readings for the simulator and previews, where
/// Apple Health has nothing to read. Every event is flagged `isSample`, imports as "Sample data
/// (development)" with unconfirmed evidence, and proves nothing about real-device HealthKit.
public struct SampleHealthTrackingProvider: TrackingProvider {
    private let calendar: Calendar
    private let days: Int

    public init(calendar: Calendar = .autoupdatingCurrent, days: Int = 14) {
        self.calendar = calendar
        self.days = days
    }

    public var sourceIDs: [TrackingSourceID] {
        [.healthSteps, .healthWorkouts, .healthWorkoutMinutes, .healthDistance, .healthSleep]
    }

    public var isFixture: Bool {
        true
    }

    public func availability(for source: TrackingSourceID) async -> TrackingAvailability {
        .available
    }

    public func authorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        .authorized
    }

    public func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        .authorized
    }

    public func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        guard sourceIDs.contains(source) else { throw TrackingError.unsupportedSource }
        let today = calendar.startOfDay(for: now)
        var events: [TrackingEvent] = []
        for offset in 0 ..< days {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today),
                  let next = calendar.date(byAdding: .day, value: 1, to: day) else { continue }
            let seed = Int(day.timeIntervalSince1970 / 86_400)
            let noon = TrackingEvent.dayStamp(day, now: now)
            let key = "sample-\(seed)"
            func event(_ measurement: Double, _ unit: TrackingUnit, start: Date = day, end: Date = next, at: Date = noon) -> TrackingEvent {
                TrackingEvent(
                    id: StableID.uuid("\(source.rawValue)|\(key)"), sourceID: source, dedupKey: key, measurement: measurement,
                    unit: unit, timestamp: at, periodStart: start, periodEnd: end, evidence: .unconfirmed, isSample: true
                )
            }
            let steps = Double(4200 + (seed * 7919) % 6400)
            let workoutDay = seed.isMultiple(of: 2)
            let workoutStart = day.addingTimeInterval(18 * 3600)
            let workoutSeconds = Double(1500 + (seed * 131) % 1500)
            switch source {
            case .healthSteps:
                events.append(event(steps, .steps))
            case .healthDistance:
                events.append(event((steps * 0.74).rounded(), .meters))
            case .healthSleep:
                events.append(event(Double(23_400 + (seed * 53) % 5400), .seconds))
            case .healthWorkouts where workoutDay && workoutStart <= now:
                events.append(event(1, .count, start: workoutStart, end: workoutStart.addingTimeInterval(workoutSeconds), at: workoutStart))
            case .healthWorkoutMinutes where workoutDay && workoutStart <= now:
                events.append(event(
                    workoutSeconds, .seconds, start: workoutStart, end: workoutStart.addingTimeInterval(workoutSeconds), at: workoutStart
                ))
            default:
                break
            }
        }
        return TrackingBatch(events: events, anchor: TrackingAnchor(lastSync: now))
    }
}

/// ⚠️ SAMPLE DATA ⚠️ Place search for previews and tests. The places are invented.
public struct FixturePlaceSearch: PlaceSearching {
    public init() {}

    public func search(_ query: String) async throws -> [PlaceResult] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        return [
            PlaceResult(
                name: "\(trimmed.capitalized) Fitness (sample)",
                subtitle: "12 Example Street",
                latitude: 37.3349,
                longitude: -122.009
            ),
            PlaceResult(name: "Riverside Climbing (sample)", subtitle: "48 Example Avenue", latitude: 37.3317, longitude: -122.0301),
        ]
    }
}

/// Scripted permission result for local UI and package tests. It never reads device data.
public actor ScriptedAppleHealthProvider: AppleHealthAuthorizing {
    public nonisolated let sourceIDs = TrackingSource.all.filter { $0.permission == .health }.map(\.id)
    public nonisolated let isFixture = true
    public private(set) var requestCount = 0
    /// The sources each scoped request named, in order, so tests can see what was asked for.
    public private(set) var requestedSources: [[TrackingSourceID]] = []
    private var status: TrackingAuthorization
    private let result: TrackingAuthorization
    private let sampleProvider: SampleHealthTrackingProvider?

    public init(
        status: TrackingAuthorization = .notDetermined,
        result: TrackingAuthorization = .requested,
        includeSampleData: Bool = false
    ) {
        self.status = status
        self.result = result
        sampleProvider = includeSampleData ? SampleHealthTrackingProvider() : nil
    }

    public func healthAuthorizationStatus() async -> TrackingAuthorization {
        status
    }

    public func requestHealthAuthorization() async -> TrackingAuthorization {
        requestCount += 1
        if result == .requested {
            status = result
        }
        return result
    }

    public func requestHealthAuthorization(for sources: [TrackingSourceID]) async -> TrackingAuthorization {
        requestedSources.append(sources)
        guard !sources.isEmpty else { return status }
        return await requestHealthAuthorization()
    }

    public func availability(for source: TrackingSourceID) async -> TrackingAvailability {
        if case let .unavailable(reason) = status {
            return .unsupported(reason: reason)
        }
        return .available
    }

    public func authorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        status
    }

    public func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        await requestHealthAuthorization()
    }

    public func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        if let sampleProvider {
            return try await sampleProvider.events(for: source, since: anchor, now: now)
        }
        return TrackingBatch(events: [], anchor: TrackingAnchor(lastSync: now))
    }
}
