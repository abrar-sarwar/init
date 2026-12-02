import Foundation
import InItCore

/// Tracking state in the local development store. Includes the raw visit log, which is why this
/// file is written with complete file protection, excluded from device backups, and never synced.
public actor LocalTrackingStore: TrackingStore {
    private static let key = "tracking"
    private let store: LocalStore
    private var cache: TrackingStoreData?

    public init(store: LocalStore) {
        self.store = store
    }

    private func loaded() async -> TrackingStoreData {
        if let cache {
            return cache
        }
        let value = await store.load(TrackingStoreData.self, key: Self.key) ?? TrackingStoreData()
        if let cache {
            return cache
        }
        cache = value
        return value
    }

    private func mutate<T: Sendable>(_ change: (inout TrackingStoreData) -> T) async -> T {
        var value = await loaded()
        // Another call may have written while this one was loading; start from the newest state.
        if let cache {
            value = cache
        }
        let before = value
        let result = change(&value)
        if value != before {
            cache = value
            await store.save(value, key: Self.key, excludedFromBackup: true)
        }
        return result
    }

    public func events(source: TrackingSourceID) async -> [TrackingEvent] {
        await loaded().events.filter { $0.sourceID == source }
    }

    public func upsert(_ events: [TrackingEvent]) async -> [TrackingEvent] {
        await mutate { $0.upsert(events) }
    }

    public func recordSync(
        events: [TrackingEvent], anchor: TrackingAnchor?, anchorKey: TrackingSourceID, at date: Date, for source: TrackingSourceID
    ) async -> [TrackingEvent] {
        await mutate { $0.recordSync(events: events, anchor: anchor, anchorKey: anchorKey, at: date, for: source) }
    }

    public func anchor(for source: TrackingSourceID) async -> TrackingAnchor? {
        await loaded().anchors[source.rawValue]
    }

    public func setAnchor(_ anchor: TrackingAnchor?, for source: TrackingSourceID) async {
        await mutate { $0.anchors[source.rawValue] = anchor }
    }

    public func gymSettings() async -> GymSettings {
        await loaded().gym
    }

    public func saveGymSettings(_ settings: GymSettings) async {
        await mutate { $0.setGym(settings) }
    }

    public func visits() async -> [RegionVisit] {
        await loaded().visits
    }

    public func recordArrival(locationID: UUID, at date: Date) async {
        await mutate { $0.recordArrival(locationID: locationID, at: date) }
    }

    public func recordDeparture(locationID: UUID, at date: Date) async {
        await mutate { $0.recordDeparture(locationID: locationID, at: date) }
    }

    public func closeUncertainVisit(locationID: UUID) async {
        await mutate { $0.closeUncertainVisit(locationID: locationID) }
    }

    public func focusSessions(goalID: GoalID?) async -> [FocusSession] {
        await loaded().focusSessions.filter { goalID == nil || $0.goalID == goalID }.sorted { $0.endedAt > $1.endedAt }
    }

    public func append(_ session: FocusSession) async {
        await mutate { $0.upsert(session) }
    }

    public func usesSampleData() async -> Bool {
        await loaded().usesSampleData
    }

    public func setUsesSampleData(_ value: Bool) async {
        await mutate { $0.usesSampleData = value }
    }

    public func isSourceEnabled(_ source: TrackingSourceID) async -> Bool {
        await loaded().isSourceEnabled(source)
    }

    public func setSource(_ source: TrackingSourceID, enabled: Bool) async {
        await mutate { $0.sourceSwitches[source.rawValue] = enabled }
    }

    public func lastSuccessfulSync(for source: TrackingSourceID) async -> Date? {
        await loaded().lastSuccessfulSync[source.rawValue]
    }

    public func recordSuccessfulSync(_ date: Date, for source: TrackingSourceID) async {
        await mutate { $0.lastSuccessfulSync[source.rawValue] = date }
    }
}
