import Foundation

// Where private body measurements, the optional health profile and weight plans are kept.
//
// These stay on the device. They are keyed by account, so signing in as someone else on the same
// phone shows that person's records and nobody else's.

public enum HealthRecordError: Error, Sendable, Hashable, LocalizedError {
    case implausibleWeight
    case futureDate
    case notEditable
    case notFound

    public var errorDescription: String? {
        switch self {
        case .implausibleWeight: "That weight doesn't look right. Check the number and the unit."
        case .futureDate: "A reading can't be dated in the future."
        case .notEditable: "Readings from Apple Health are changed in the Health app. You can remove it here and add your own."
        case .notFound: "That reading is no longer there."
        }
    }
}

/// The rules for body measurements, with no storage attached.
public enum WeightLedger {
    /// A typed reading and a Health reading this close in value on the same day are the same weigh-in.
    public static let sameReadingTolerance = 0.05
    /// Clock skew allowed before a reading counts as dated in the future.
    static let futureAllowance: TimeInterval = 300

    public static func validate(_ measurement: WeightMeasurement, now: Date) throws {
        guard measurement.kilograms.isFinite, WeightPlanRules.plausibleKilograms.contains(measurement.kilograms) else {
            throw HealthRecordError.implausibleWeight
        }
        guard measurement.measuredAt <= now.addingTimeInterval(futureAllowance) else { throw HealthRecordError.futureDate }
    }

    /// An existing reading that an imported one repeats: the same Health sample, or a reading the
    /// person typed on the same day with the same value.
    public static func duplicate(
        of candidate: WeightMeasurement,
        in existing: [WeightMeasurement],
        calendar: Calendar
    ) -> WeightMeasurement? {
        existing.first { other in
            guard other.ownerID == candidate.ownerID else { return false }
            switch (candidate.provenance, other.provenance) {
            case let (.appleHealth(a), .appleHealth(b)):
                // The sample is the identity, whatever id this app gave the record.
                return a == b
            case (.appleHealth, .manual), (.manual, .appleHealth):
                return other.id != candidate.id && calendar.isDate(other.measuredAt, inSameDayAs: candidate.measuredAt)
                    && abs(other.kilograms - candidate.kilograms) <= sameReadingTolerance
            default:
                return false
            }
        }
    }
}

/// Storage shape shared by the on-device and in-memory stores.
public struct HealthRecordsBook: Sendable, Codable, Hashable {
    /// Bumped when the shape changes. Missing fields decode to defaults; nothing is discarded.
    public var schemaVersion = 1
    public var measurements: [WeightMeasurement] = []
    public var profiles: [String: HealthProfile] = [:]
    public var plans: [WeightPlan] = []
    /// Health samples the person removed here, per account, so the next import leaves them out.
    public var hiddenSamples: [String: [String]] = [:]
    /// When weights were last read from Apple Health successfully, per account.
    public var lastHealthImport: [String: Date] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case measurements
        case profiles
        case plans
        case hiddenSamples
        case lastHealthImport
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        measurements = try c.decodeIfPresent([WeightMeasurement].self, forKey: .measurements) ?? []
        profiles = try c.decodeIfPresent([String: HealthProfile].self, forKey: .profiles) ?? [:]
        plans = try c.decodeIfPresent([WeightPlan].self, forKey: .plans) ?? []
        hiddenSamples = try c.decodeIfPresent([String: [String]].self, forKey: .hiddenSamples) ?? [:]
        lastHealthImport = try c.decodeIfPresent([String: Date].self, forKey: .lastHealthImport) ?? [:]
    }

    /// Newest first.
    public func measurements(for user: UserID) -> [WeightMeasurement] {
        measurements.filter { $0.ownerID == user }.sorted { $0.measuredAt > $1.measuredAt }
    }

    /// Adds a reading, or replaces the manual one with the same id.
    public mutating func save(_ measurement: WeightMeasurement, now: Date) throws {
        try WeightLedger.validate(measurement, now: now)
        if let index = measurements.firstIndex(where: { $0.id == measurement.id }) {
            guard measurements[index].ownerID == measurement.ownerID else { throw HealthRecordError.notFound }
            guard measurements[index].provenance.isManual else { throw HealthRecordError.notEditable }
            measurements[index] = measurement
            return
        }
        measurements.append(measurement)
    }

    public mutating func delete(id: UUID, owner: UserID) throws {
        guard let index = measurements.firstIndex(where: { $0.id == id && $0.ownerID == owner }) else { throw HealthRecordError.notFound }
        if case let .appleHealth(sampleID) = measurements[index].provenance {
            var hidden = hiddenSamples[owner.description] ?? []
            if !hidden.contains(sampleID) {
                hidden.append(sampleID)
            }
            hiddenSamples[owner.description] = hidden
        }
        measurements.remove(at: index)
    }

    /// Adds Health readings that are not already here. Returns how many were new.
    public mutating func importHealth(_ incoming: [WeightMeasurement], for user: UserID, calendar: Calendar, now: Date) -> Int {
        let hidden = Set(hiddenSamples[user.description] ?? [])
        var added = 0
        for measurement in incoming where measurement.ownerID == user {
            guard case let .appleHealth(sampleID) = measurement.provenance, !hidden.contains(sampleID) else { continue }
            guard (try? WeightLedger.validate(measurement, now: now)) != nil,
                  !measurements.contains(where: { $0.id == measurement.id }),
                  WeightLedger.duplicate(of: measurement, in: measurements, calendar: calendar) == nil else { continue }
            measurements.append(measurement)
            added += 1
        }
        lastHealthImport[user.description] = now
        return added
    }

    public func plan(for goalID: GoalID) -> WeightPlan? {
        plans.first { $0.goalID == goalID }
    }

    public mutating func save(_ plan: WeightPlan) {
        if let index = plans.firstIndex(where: { $0.goalID == plan.goalID }) {
            // A plan belongs to whoever made it; another account can't overwrite it.
            guard plans[index].ownerID == plan.ownerID else { return }
            plans[index] = plan
        } else {
            plans.append(plan)
        }
    }
}

/// Private body measurements, the optional health profile and weight plans, per account.
public protocol HealthRecordsRepository: Sendable {
    /// Newest first.
    func measurements(for user: UserID) async -> [WeightMeasurement]
    func save(_ measurement: WeightMeasurement, now: Date) async throws
    func deleteMeasurement(id: UUID, owner: UserID) async throws
    /// Adds readings from Apple Health that are not already here. Returns how many were new.
    func importHealthMeasurements(_ incoming: [WeightMeasurement], for user: UserID, calendar: Calendar, now: Date) async -> Int
    func lastHealthImport(for user: UserID) async -> Date?
    func profile(for user: UserID) async -> HealthProfile?
    func setProfile(_ profile: HealthProfile, for user: UserID) async
    func plans(for user: UserID) async -> [WeightPlan]
    func plan(for goalID: GoalID) async -> WeightPlan?
    func save(_ plan: WeightPlan) async
}

/// Reads weight and height from Apple Health, behind their own permission. Never requested with the
/// activity types: asking for body measurements is a separate, explained step. Read-only.
public protocol BodyMeasurementReading: Sendable {
    func authorization() async -> TrackingAuthorization
    func requestAuthorization() async -> TrackingAuthorization
    /// Weights in the interval, oldest first. No data is an empty list, never a zero.
    func weights(for user: UserID, in interval: DateInterval, now: Date) async throws -> [WeightMeasurement]
    /// The most recent height in Health, if there is one.
    func latestHeightCentimeters() async throws -> Double?
}
