import Foundation
import InItCore

/// Tracking state in the local development store. Includes the raw visit log, which is why this
/// file is written with complete file protection, excluded from device backups, and never synced.
///
/// Everything in it belongs to one account: the source switches (including the opt-in insights), saved
/// gyms, visits, readings and anchors are kept per user id, so a second account on the same phone starts
/// clean and never inherits the first one's choices or places. A file written before that (one flat
/// value) is given to the first account that signs in, once.
public actor LocalTrackingStore: TrackingStore, LocalDataWiping {
    struct Persisted: Codable, Sendable {
        var schemaVersion = 2
        var accounts: [String: TrackingStoreData] = [:]
        /// Whether the one-time hand-over of the older, unkeyed data has happened.
        var legacyClaimed = false
        /// The account that was last signed in, so a background event after a relaunch lands with it.
        var lastOwner: String?

        init() {}

        private enum CodingKeys: String, CodingKey {
            case schemaVersion
            case accounts
            case legacyClaimed
            case lastOwner
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
            // Required: a flat, older file has no "accounts" and is read as the older shape instead.
            accounts = try c.decode([String: TrackingStoreData].self, forKey: .accounts)
            legacyClaimed = try c.decodeIfPresent(Bool.self, forKey: .legacyClaimed) ?? false
            lastOwner = try c.decodeIfPresent(String.self, forKey: .lastOwner)
        }
    }

    static let key = "tracking"
    /// Where data goes while nobody is bound. Never handed to an account after the first claim.
    static let deviceBucket = "device"
    private let store: LocalStore
    private var cache: Persisted?
    private var active: String?

    public init(store: LocalStore) {
        self.store = store
    }

    private func persisted() async -> Persisted {
        if let cache {
            return cache
        }
        var value: Persisted
        if let current = await store.loadIfDecodable(Persisted.self, key: Self.key) {
            value = current
        } else if let legacy = await store.load(TrackingStoreData.self, key: Self.key) {
            value = Persisted()
            value.accounts[Self.deviceBucket] = legacy
        } else {
            value = Persisted()
        }
        if let cache {
            return cache
        }
        cache = value
        if active == nil {
            active = value.lastOwner
        }
        return value
    }

    private var bucket: String {
        active ?? Self.deviceBucket
    }

    public func bindAccount(_ userID: UserID?) async {
        var value = await persisted()
        guard let userID else {
            active = nil
            return
        }
        let name = userID.description
        active = name
        var changed = value.lastOwner != name
        value.lastOwner = name
        if !value.legacyClaimed {
            // The first account to sign in inherits what was recorded before accounts were kept apart.
            if value.accounts[name] == nil, let legacy = value.accounts[Self.deviceBucket] {
                value.accounts[name] = legacy
            }
            value.accounts[Self.deviceBucket] = nil
            value.legacyClaimed = true
            changed = true
        } else if value.accounts[Self.deviceBucket] != nil {
            // Recorded while nobody was signed in: it was never anyone's.
            value.accounts[Self.deviceBucket] = nil
            changed = true
        }
        cache = value
        if changed {
            await store.save(value, key: Self.key, excludedFromBackup: true)
        }
    }

    public func wipeLocalData(for userID: UserID) async {
        var value = await persisted()
        let name = userID.description
        guard value.accounts[name] != nil || value.lastOwner == name else { return }
        value.accounts[name] = nil
        if value.lastOwner == name {
            value.lastOwner = nil
        }
        if active == name {
            active = nil
        }
        cache = value
        await store.save(value, key: Self.key, excludedFromBackup: true)
    }

    private func loaded() async -> TrackingStoreData {
        await persisted().accounts[bucket] ?? TrackingStoreData()
    }

    private func mutate<T: Sendable>(_ change: (inout TrackingStoreData) -> T) async -> T {
        var all = await persisted()
        // Another call may have written while this one was loading; start from the newest state.
        if let cache {
            all = cache
        }
        let name = bucket
        var value = all.accounts[name] ?? TrackingStoreData()
        let before = value
        let result = change(&value)
        if value != before {
            all.accounts[name] = value
            cache = all
            await store.save(all, key: Self.key, excludedFromBackup: true)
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
