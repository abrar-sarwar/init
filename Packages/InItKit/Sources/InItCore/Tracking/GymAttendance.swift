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
    /// Goals tracked from Apple Health workouts that also count a visit to a saved place. Kept here,
    /// with the places themselves, because both stay on the device. `nil` in data saved before this
    /// existed, which means no goal does.
    public var pickupGoalIDs: [GoalID]?
    /// The system monitors a limited number of regions per app.
    public static let maximumLocations = 10

    public init(preference: WorkoutPlacePreference? = nil, locations: [GymLocation] = [], pickupGoalIDs: [GoalID]? = nil) {
        self.preference = preference
        self.locations = locations
        self.pickupGoalIDs = pickupGoalIDs
    }

    /// Whether a visit to a saved place counts toward `goalID`.
    public func countsVisits(for goalID: GoalID) -> Bool {
        pickupGoalIDs?.contains(goalID) ?? false
    }

    public mutating func setCountsVisits(_ counts: Bool, for goalID: GoalID) {
        var ids = (pickupGoalIDs ?? []).filter { $0 != goalID }
        if counts {
            ids.append(goalID)
        }
        pickupGoalIDs = ids.isEmpty ? nil : ids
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

// MARK: - Gym visits on a workout goal

/// Lets a goal tracked from Apple Health workouts also count a visit to the gym the person saved.
///
/// The two signals describe the same thing from different sides: a workout recorded in Health, and
/// time spent at the gym. Either is enough for a session, and both together are still one session:
///
/// - a stay that overlaps a recorded workout adds nothing, because the workout already counted it;
/// - a stay with no workout recorded during it counts once, as "attendance detected";
/// - a workout anywhere else counts exactly as it did before.
///
/// Health data can arrive late (a watch syncing hours after the session), so a stay may be counted
/// first and matched to a workout afterwards. The plan therefore says which entries to remove as
/// well as which to record, and each entry's id comes from the goal and the stay, so applying the
/// same plan twice changes nothing.
public enum GymPickup {
    public struct Plan: Sendable, Hashable {
        /// Entries for stays no recorded workout accounts for.
        public var record: [ProgressEntry]
        /// Entries recorded earlier for stays a workout now accounts for.
        public var superseded: [ProgressEntryID]

        public init(record: [ProgressEntry] = [], superseded: [ProgressEntryID] = []) {
            self.record = record
            self.superseded = superseded
        }
    }

    /// Stamped on the entries this makes, so the activity log can say where they came from.
    public static let note = "Gym visit"

    /// Visits can stand in for a session only on a goal that counts workouts one at a time (or as a
    /// yes/no for the period). Minutes, steps and distance are measurements a visit can't supply.
    public static func applies(to goal: Goal) -> Bool {
        guard goal.tracking == .automaticWhenAuthorized, goal.trackingSource == .healthWorkouts, !goal.isArchived else { return false }
        switch goal.target.metric {
        case .count, .completion: return true
        case .duration, .quantity: return false
        }
    }

    /// Whether a goal of this shape could count gym visits, before any source has been chosen for it.
    public static func suits(metric: GoalMetric, category: GoalCategory) -> Bool {
        guard TrackingImporter.suitableSources(metric: metric, category: category).contains(.healthWorkouts) else { return false }
        switch metric {
        case .count, .completion: return true
        case .duration, .quantity: return false
        }
    }

    static func entryID(goal: GoalID, key: String) -> ProgressEntryID {
        ProgressEntryID(StableID.uuid("\(goal.rawValue.uuidString)|\(TrackingSourceID.gymAttendance.rawValue)|pickup|\(key)"))
    }

    /// - Parameters:
    ///   - visits: the device's raw visit log.
    ///   - workouts: the Health workouts already read for this account. Sample readings never
    ///     account for a real visit.
    public static func plan(
        for goal: Goal,
        visits: [RegionVisit],
        workouts: [TrackingEvent],
        calendar: Calendar = .autoupdatingCurrent,
        now: Date
    ) -> Plan {
        guard applies(to: goal) else { return Plan() }
        let since = max(goal.startDate, goal.trackingSince ?? goal.startDate)
        let recorded = workouts.filter { $0.sourceID == .healthWorkouts && !$0.isSample && $0.measurement > 0 }
        var plan = Plan()
        var periodsWithVisit: [Date: AttendanceEvaluator.Stay] = [:]
        for stay in AttendanceEvaluator.stays(from: visits, now: now).sorted(by: { ($0.start, $0.locationID.uuidString) < (
            $1.start,
            $1.locationID.uuidString
        ) }) {
            let day = calendar.startOfDay(for: stay.start)
            let nextDay = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            // The same window the importer uses for a day's reading: the day has to reach into the
            // time this goal has been tracked.
            guard nextDay > since else { continue }
            // Noon of the day, never the arrival time, so progress can't be read back as a timetable.
            let stamp = max(TrackingEvent.dayStamp(day, now: now), goal.startDate)
            guard stamp <= now else { continue }
            if goal.target.metric == .completion {
                let period = period(for: goal, containing: stamp, calendar: calendar)
                if periodsWithVisit[period] == nil {
                    periodsWithVisit[period] = stay
                }
                continue
            }
            let id = entryID(goal: goal.id, key: "\(stay.locationID.uuidString)|\(Int(stay.start.timeIntervalSince1970))")
            if recorded.contains(where: { $0.periodStart < stay.end && $0.periodEnd > stay.start }) {
                plan.superseded.append(id)
            } else {
                plan.record.append(ProgressEntry(
                    id: id, goalID: goal.id, value: 1, recordedAt: stamp, source: .location, evidence: .attendanceDetected, note: note
                ))
            }
        }
        // A yes/no goal is done once per period. A workout in the period already says yes, so a
        // visit only speaks for a period Health has nothing in.
        for (start, stay) in periodsWithVisit {
            let id = entryID(goal: goal.id, key: "completion|\(Int(start.timeIntervalSince1970))")
            let covered = recorded.contains { workout in
                workout.periodEnd > since && workout.timestamp <= now
                    && period(for: goal, containing: max(workout.timestamp, goal.startDate), calendar: calendar) == start
            }
            if covered {
                plan.superseded.append(id)
            } else {
                let day = calendar.startOfDay(for: stay.start)
                plan.record.append(ProgressEntry(
                    id: id, goalID: goal.id, value: 1, recordedAt: max(TrackingEvent.dayStamp(day, now: now), goal.startDate),
                    source: .location, evidence: .attendanceDetected, note: note
                ))
            }
        }
        plan.record.sort { ($0.recordedAt, $0.id.description) < ($1.recordedAt, $1.id.description) }
        plan.superseded.sort { $0.description < $1.description }
        return plan
    }

    /// The commitment period a moment falls in, by the same boundaries the importer uses.
    private static func period(for goal: Goal, containing date: Date, calendar: Calendar) -> Date {
        switch goal.target.cadence {
        case .daily: calendar.startOfDay(for: date)
        case .weekly: calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        case .monthly: calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        case .total: goal.startDate
        }
    }
}
