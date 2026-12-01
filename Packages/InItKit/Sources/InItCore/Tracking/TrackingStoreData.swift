import Foundation

/// The whole device-local tracking state as one value, with the mutation rules in one place so the
/// in-memory and on-disk stores behave identically.
public struct TrackingStoreData: Sendable, Codable, Hashable {
    /// Bumped when the shape changes. Missing fields decode to defaults; nothing is discarded.
    public var schemaVersion = 1
    public var events: [TrackingEvent] = []
    public var anchors: [String: TrackingAnchor] = [:]
    public var gym = GymSettings()
    public var visits: [RegionVisit] = []
    public var focusSessions: [FocusSession] = []
    public var usesSampleData = false
    /// The person's own on/off choice per integration. A source with no entry follows
    /// `TrackingRegistry.isEnabledByDefault`: on for everything except opt-in personal insights.
    public var sourceSwitches: [String: Bool] = [:]
    /// When each source last read successfully (even if it had nothing new). Keyed by source id.
    public var lastSuccessfulSync: [String: Date] = [:]

    public init() {}

    public func isSourceEnabled(_ source: TrackingSourceID) -> Bool {
        sourceSwitches[source.rawValue] ?? TrackingRegistry.isEnabledByDefault(source)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case events
        case anchors
        case gym
        case visits
        case focusSessions
        case usesSampleData
        case sourceSwitches
        case lastSuccessfulSync
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        events = try c.decodeIfPresent([TrackingEvent].self, forKey: .events) ?? []
        anchors = try c.decodeIfPresent([String: TrackingAnchor].self, forKey: .anchors) ?? [:]
        gym = try c.decodeIfPresent(GymSettings.self, forKey: .gym) ?? GymSettings()
        visits = try c.decodeIfPresent([RegionVisit].self, forKey: .visits) ?? []
        focusSessions = try c.decodeIfPresent([FocusSession].self, forKey: .focusSessions) ?? []
        usesSampleData = try c.decodeIfPresent(Bool.self, forKey: .usesSampleData) ?? false
        sourceSwitches = try c.decodeIfPresent([String: Bool].self, forKey: .sourceSwitches) ?? [:]
        lastSuccessfulSync = try c.decodeIfPresent([String: Date].self, forKey: .lastSuccessfulSync) ?? [:]
    }

    /// Visits older than this are dropped: only what attendance needs is kept.
    public static let visitRetention: TimeInterval = 60 * 86_400

    public mutating func upsert(_ incoming: [TrackingEvent]) -> [TrackingEvent] {
        var index = Dictionary(events.enumerated().map { ($1.storageIdentity, $0) }, uniquingKeysWith: { first, _ in first })
        var changed: [TrackingEvent] = []
        for var event in incoming {
            if let position = index[event.storageIdentity] {
                let existing = events[position]
                // Keep the stored id so anything derived from it stays stable.
                event = TrackingEvent(
                    id: existing.id, sourceID: event.sourceID, dedupKey: event.dedupKey, measurement: event.measurement,
                    unit: event.unit, timestamp: event.timestamp, periodStart: event.periodStart, periodEnd: event.periodEnd,
                    evidence: event.evidence, syncStatus: existing.syncStatus, isSample: event.isSample, healthOwnerID: event.healthOwnerID
                )
                if event != existing {
                    events[position] = event
                    changed.append(event)
                }
            } else {
                index[event.storageIdentity] = events.count
                events.append(event)
                changed.append(event)
            }
        }
        return changed
    }

    public mutating func recordArrival(locationID: UUID, at date: Date) {
        // A second arrival without a departure is the same stay.
        guard !visits.contains(where: { $0.locationID == locationID && $0.departedAt == nil }) else { return }
        visits.append(RegionVisit(locationID: locationID, arrivedAt: date))
        visits.removeAll { ($0.departedAt ?? $0.arrivedAt) < date.addingTimeInterval(-Self.visitRetention) }
    }

    public mutating func recordDeparture(locationID: UUID, at date: Date) {
        guard let index = visits.lastIndex(where: { $0.locationID == locationID && $0.departedAt == nil }) else { return }
        visits[index].departedAt = max(date, visits[index].arrivedAt)
    }

    /// Closes an open visit whose real departure time is unknown (the device only learned later that
    /// the person is no longer there). It is closed at its arrival, so it earns no attendance.
    public mutating func closeUncertainVisit(locationID: UUID) {
        guard let index = visits.lastIndex(where: { $0.locationID == locationID && $0.departedAt == nil }) else { return }
        visits[index].departedAt = visits[index].arrivedAt
    }

    /// Adds or replaces a focus session by id, so a retried save never lists it twice.
    public mutating func upsert(_ session: FocusSession) {
        if let index = focusSessions.firstIndex(where: { $0.id == session.id }) {
            focusSessions[index] = session
        } else {
            focusSessions.append(session)
        }
    }

    /// Removing a saved place also removes its visit history.
    public mutating func setGym(_ settings: GymSettings) {
        var settings = settings
        settings.locations = Array(settings.locations.prefix(GymSettings.maximumLocations))
        let kept = Set(settings.locations.map(\.id))
        visits.removeAll { !kept.contains($0.locationID) }
        gym = settings
    }
}
