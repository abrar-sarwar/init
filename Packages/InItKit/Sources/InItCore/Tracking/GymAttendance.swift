import Foundation

/// Where someone usually works out. Optional, and "prefer not to say" is a complete answer.
public enum WorkoutPlacePreference: String, Sendable, Codable, CaseIterable, Identifiable {
    case commercialGym
    case homeGym
    case outdoors
    case multiple
    case other
    case preferNotToSay

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .commercialGym: "A gym"
        case .homeGym: "At home"
        case .outdoors: "Outdoors"
        case .multiple: "A few places"
        case .other: "Somewhere else"
        case .preferNotToSay: "Prefer not to say"
        }
    }

    /// Whether saving specific places makes sense for this answer.
    public var usesSavedPlaces: Bool {
        self == .commercialGym || self == .multiple || self == .other
    }
}

/// A place the user saved for attendance detection. Stays on the device.
public struct GymLocation: Identifiable, Sendable, Codable, Hashable {
    public let id: UUID
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var radiusMeters: Double

    public init(id: UUID = UUID(), name: String, latitude: Double, longitude: Double, radiusMeters: Double = 120) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
    }
}

public struct GymSettings: Sendable, Codable, Hashable {
    public var preference: WorkoutPlacePreference?
    public var locations: [GymLocation]
    /// The system monitors a limited number of regions per app.
    public static let maximumLocations = 10

    public init(preference: WorkoutPlacePreference? = nil, locations: [GymLocation] = []) {
        self.preference = preference
        self.locations = locations
    }
}

/// A raw arrival/departure at a saved place. Private: never leaves the tracking store.
public struct RegionVisit: Sendable, Codable, Hashable {
    public let locationID: UUID
    public var arrivedAt: Date
    public var departedAt: Date?

    public init(locationID: UUID, arrivedAt: Date, departedAt: Date? = nil) {
        self.locationID = locationID
        self.arrivedAt = arrivedAt
        self.departedAt = departedAt
    }
}

public struct PlaceResult: Identifiable, Sendable, Hashable {
    public let id: UUID
    public let name: String
    public let subtitle: String
    public let latitude: Double
    public let longitude: Double

    public init(id: UUID = UUID(), name: String, subtitle: String, latitude: Double, longitude: Double) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Place search (MapKit on device).
public protocol PlaceSearching: Sendable {
    func search(_ query: String) async throws -> [PlaceResult]
}

/// Region monitoring for saved places (Core Location on device).
public protocol GymAttendanceMonitoring: Sendable {
    func availability() async -> TrackingAvailability
    func authorization() async -> TrackingAuthorization
    func requestAuthorization() async -> TrackingAuthorization
    /// Replaces the monitored set. Passing an empty list stops monitoring.
    func monitor(_ locations: [GymLocation]) async
}

/// Turns raw visits into attendance events. Pure, so the dwell and privacy rules are testable.
public enum AttendanceEvaluator {
    /// A stay has to last this long to count as a visit rather than walking past.
    public static let minimumDwell: TimeInterval = 20 * 60
    /// Stepping out briefly doesn't split a visit in two.
    public static let mergeGap: TimeInterval = 30 * 60
    /// No single stay counts for longer than this.
    public static let maximumStay: TimeInterval = 6 * 3600

    public struct Stay: Sendable, Hashable {
        public let locationID: UUID
        public let start: Date
        public let end: Date
    }

    public static func stays(from visits: [RegionVisit], now: Date) -> [Stay] {
        // Only visits with a recorded departure count. An arrival with no departure might be someone
        // still there, or an exit the device never saw; guessing would invent attendance.
        let closed: [Stay] = visits.compactMap { visit in
            guard let departedAt = visit.departedAt, visit.arrivedAt <= now else { return nil }
            let end = min(max(departedAt, visit.arrivedAt), visit.arrivedAt.addingTimeInterval(maximumStay), now)
            return Stay(locationID: visit.locationID, start: visit.arrivedAt, end: end)
        }
        var merged: [Stay] = []
        for stay in closed.sorted(by: { ($0.locationID.uuidString, $0.start) < ($1.locationID.uuidString, $1.start) }) {
            if let last = merged.last, last.locationID == stay.locationID, stay.start.timeIntervalSince(last.end) <= mergeGap {
                merged[merged.count - 1] = Stay(locationID: last.locationID, start: last.start, end: max(last.end, stay.end))
            } else {
                merged.append(stay)
            }
        }
        return merged.filter { $0.end.timeIntervalSince($0.start) >= minimumDwell }
    }

    /// One event per qualifying stay. A recorded workout that overlaps the stay upgrades the
    /// evidence; its absence changes nothing else. People train at other gyms, at home and outside.
    ///
    /// The event's timestamp is the middle of that calendar day, not the arrival time, so progress
    /// derived from it can't be used to reconstruct when someone came and went.
    public static func events(visits: [RegionVisit], workouts: [TrackingEvent], calendar: Calendar, now: Date) -> [TrackingEvent] {
        stays(from: visits, now: now).map { stay in
            let corroborated = workouts.contains { $0.periodStart < stay.end && $0.periodEnd > stay.start && !$0.isSample }
            let day = calendar.startOfDay(for: stay.start)
            return TrackingEvent(
                id: StableID.uuid("gym-event|\(stay.locationID.uuidString)|\(Int(stay.start.timeIntervalSince1970))"),
                sourceID: .gymAttendance,
                dedupKey: "\(stay.locationID.uuidString)|\(Int(stay.start.timeIntervalSince1970))",
                measurement: 1,
                unit: .count,
                timestamp: TrackingEvent.dayStamp(day, now: now),
                periodStart: day,
                periodEnd: calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400),
                evidence: corroborated ? .deviceCorroborated : .attendanceDetected
            )
        }
    }
}

/// Reads attendance from the device-local visit log. No system framework involved: the monitor
/// writes visits, this turns them into events.
public struct GymAttendanceProvider: TrackingProvider {
    private let store: any TrackingStore
    private let monitor: (any GymAttendanceMonitoring)?
    private let calendar: Calendar

    public init(store: any TrackingStore, monitor: (any GymAttendanceMonitoring)?, calendar: Calendar = .autoupdatingCurrent) {
        self.store = store
        self.monitor = monitor
        self.calendar = calendar
    }

    public var sourceIDs: [TrackingSourceID] {
        [.gymAttendance]
    }

    public var isFixture: Bool {
        false
    }

    public func availability(for source: TrackingSourceID) async -> TrackingAvailability {
        guard let monitor else { return .unsupported(reason: "Location monitoring isn't available in this build.") }
        return await monitor.availability()
    }

    public func authorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        guard let monitor else { return .unavailable(reason: "Location monitoring isn't available in this build.") }
        return await monitor.authorization()
    }

    public func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization {
        guard let monitor else { return .unavailable(reason: "Location monitoring isn't available in this build.") }
        let result = await monitor.requestAuthorization()
        if result.mayHaveAccess {
            await monitor.monitor(store.gymSettings().locations)
        }
        return result
    }

    public func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch {
        guard source == .gymAttendance else { throw TrackingError.unsupportedSource }
        let workouts = await store.events(source: .healthWorkouts)
        let events = await AttendanceEvaluator.events(visits: store.visits(), workouts: workouts, calendar: calendar, now: now)
        return TrackingBatch(events: events, anchor: TrackingAnchor(lastSync: now))
    }
}
