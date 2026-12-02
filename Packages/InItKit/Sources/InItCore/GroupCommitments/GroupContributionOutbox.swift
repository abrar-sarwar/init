import Foundation

/// What this device remembers, per signed-in user, about contributions it has sent automatically:
/// the last value the server acknowledged for each day, so only changed days are sent again, plus the
/// retry and suspension state. Nothing here is a reading: day totals in the commitment's unit only.
public struct GroupContributionOutbox: Sendable, Codable, Hashable {
    public struct Entry: Sendable, Codable, Hashable {
        /// Keyed by `LocalDay.key`.
        public var acknowledged: [String: AcknowledgedContributionDay] = [:]
        /// Set when the server refused a contribution: nothing more is sent until the member's standing in
        /// the commitment changes (the fingerprint differs). No retry storm.
        public var suspendedFingerprint: String?
        public var failureCount = 0
        public var retryAfter: Date?

        public init() {}
    }

    /// Keyed by the commitment id.
    public var commitments: [String: Entry] = [:]
    /// The device's time zones over time, so a day stays on the day it was measured in.
    public var zoneEras: [ContributionZoneEra] = []

    public init() {}

    public static func key(_ id: GroupCommitmentID) -> String {
        id.rawValue.uuidString
    }

    public func entry(_ id: GroupCommitmentID) -> Entry {
        commitments[Self.key(id)] ?? Entry()
    }

    public mutating func setEntry(_ entry: Entry, for id: GroupCommitmentID) {
        commitments[Self.key(id)] = entry
    }

    /// Stops sending for a commitment and forgets what was acknowledged. What the server holds stays (ADR 0017).
    public mutating func purge(_ id: GroupCommitmentID) {
        commitments[Self.key(id)] = nil
    }

    /// Notes the device zone, once per change. The first era reaches back to the beginning of time.
    public mutating func recordZone(_ timeZoneID: String, at date: Date) {
        guard zoneEras.last?.timeZoneID != timeZoneID else { return }
        zoneEras.append(ContributionZoneEra(since: zoneEras.isEmpty ? .distantPast : date, timeZoneID: timeZoneID))
        if zoneEras.count > 50 {
            zoneEras.removeFirst(zoneEras.count - 50)
        }
    }

    /// 1, 2, 4 ... minutes, at most six hours.
    public static func backoff(afterFailures count: Int) -> TimeInterval {
        min(6 * 3600, 60 * pow(2, Double(max(0, min(count, 20) - 1))))
    }
}

/// The per-user outbox on the device. Every call names the user, so a second account never sees the first's.
public protocol GroupContributionOutboxStoring: Sendable {
    func outbox(for user: UserID) async -> GroupContributionOutbox
    func update(for user: UserID, _ change: @Sendable (inout GroupContributionOutbox) -> Void) async
}
