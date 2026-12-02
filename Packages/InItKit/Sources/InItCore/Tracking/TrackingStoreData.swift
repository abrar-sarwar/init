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

    /// Observations older than this are dropped when a source syncs (about thirteen months). Progress
    /// they already produced stays; focus sessions are kept, because achievements are fed by them.
    public static let eventRetention: TimeInterval = 400 * 86_400

    /// Drops observations whose period ended more than `eventRetention` before `now`.
    @discardableResult
    public mutating func pruneEvents(now: Date) -> Int {
        let cutoff = now.addingTimeInterval(-Self.eventRetention)
        let before = events.count
        events.removeAll { $0.periodEnd < cutoff }
        return before - events.count
    }

    /// One source's sync as a single change: its events, its anchor and the time it last read.
    public mutating func recordSync(
        events incoming: [TrackingEvent],
        anchor: TrackingAnchor?,
        anchorKey: TrackingSourceID,
        at date: Date,
        for source: TrackingSourceID,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [TrackingEvent] {
        let changed = upsert(incoming, calendar: calendar)
        pruneEvents(now: date)
        anchors[anchorKey.rawValue] = anchor
        lastSuccessfulSync[source.rawValue] = date
        return changed
    }

    /// The part of a whole-day dedup key before its day ("day", "night"), and whether the rest is a
    /// calendar day ("yyyy-MM-dd") or an old epoch second.
    private static func dayKeyParts(_ key: String) -> (prefix: String, isCalendarDay: Bool)? {
        for prefix in ["day", "night"] where key.hasPrefix(prefix + "-") {
            let rest = key.dropFirst(prefix.count + 1)
            if !rest.isEmpty, rest.allSatisfy(\.isNumber) {
                return (prefix, false)
            }
            if DayKey(rawValue: String(rest)).isValid {
                return (prefix, true)
            }
        }
        return nil
    }

    /// The calendar day an old epoch-keyed whole-day event measured: the day of the middle of its
    /// period (the day of its end for a night's sleep). The middle survives a time-zone shift of up to
    /// twelve hours; a larger jump may leave a day unmatched, which then simply ages out.
    private static func legacyDay(of event: TrackingEvent, prefix: String, calendar: Calendar) -> DayKey {
        if prefix == "night" {
            return DayKey(event.periodEnd, calendar: calendar)
        }
        let middle = event.periodStart.addingTimeInterval(event.periodEnd.timeIntervalSince(event.periodStart) / 2)
        return DayKey(middle, calendar: calendar)
    }

    /// Inserts or updates events by identity. A whole-day event keyed by calendar day ("day-2026-12-01")
    /// also absorbs a stored event for the same day that still carries an old epoch key
    /// ("day-1764547200"), keeping the stored key so the progress entry derived from it keeps its id; a
    /// second old-style event for the same day (stored after a time-zone change) is dropped.
    public mutating func upsert(_ incoming: [TrackingEvent], calendar: Calendar = .autoupdatingCurrent) -> [TrackingEvent] {
        var index = Dictionary(events.enumerated().map { ($1.storageIdentity, $0) }, uniquingKeysWith: { first, _ in first })
        var changed: [TrackingEvent] = []
        for var event in incoming {
            if index[event.storageIdentity] == nil, let parts = Self.dayKeyParts(event.dedupKey), parts.isCalendarDay,
               let label = event.dedupKey.split(separator: "-", maxSplits: 1).last.map({ DayKey(rawValue: String($0)) })
            {
                let matches = events.indices.filter { position in
                    let stored = events[position]
                    guard stored.sourceID == event.sourceID, stored.healthOwnerID == event.healthOwnerID,
                          stored.isSample == event.isSample,
                          let storedParts = Self.dayKeyParts(stored.dedupKey), !storedParts.isCalendarDay,
                          storedParts.prefix == parts.prefix else { return false }
                    return Self.legacyDay(of: stored, prefix: parts.prefix, calendar: calendar) == label
                }
                if let keep = matches.first {
                    let stored = events[keep]
                    event = TrackingEvent(
                        id: stored.id, sourceID: event.sourceID, dedupKey: stored.dedupKey, measurement: event.measurement,
                        unit: event.unit, timestamp: event.timestamp, periodStart: event.periodStart, periodEnd: event.periodEnd,
                        evidence: event.evidence, syncStatus: stored.syncStatus, isSample: event.isSample,
                        healthOwnerID: event.healthOwnerID
                    )
                    if matches.count > 1 {
                        let drop = Set(matches.dropFirst())
                        events = events.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
                        index = Dictionary(events.enumerated().map { ($1.storageIdentity, $0) }, uniquingKeysWith: { first, _ in first })
                    }
                }
            }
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
