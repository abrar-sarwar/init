import Foundation

/// A calendar day with no time and no zone: "1 December 2026". Group commitments count days the way
/// each member lives them, so a day is compared as a date, never as 24 hours. That makes clock changes
/// (a 23-hour or 25-hour day) irrelevant: the arithmetic here never touches an instant.
public struct LocalDay: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// "2026-12-01", the form the server stores.
    public var key: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public var description: String {
        key
    }

    public init?(key: String) {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1 ... 12).contains(parts[1]), (1 ... 31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let value = LocalDay(key: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unreadable day \(text)"))
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(key)
    }

    public static func < (lhs: LocalDay, rhs: LocalDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    // MARK: Civil arithmetic (proleptic Gregorian, days since 1970-01-01)

    /// Days since 1 January 1970.
    public var ordinal: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    public init(ordinal: Int) {
        let z = ordinal + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        self.init(year: yoe + era * 400 + (m <= 2 ? 1 : 0), month: m, day: d)
    }

    public func adding(days: Int) -> LocalDay {
        LocalDay(ordinal: ordinal + days)
    }

    /// Days from `other` to `self` (negative when `self` is earlier).
    public func days(since other: LocalDay) -> Int {
        ordinal - other.ordinal
    }

    /// 0 for Monday through 6 for Sunday. Weeks start on Monday everywhere in group commitments,
    /// so every member and the server agree on which week a day belongs to.
    public var weekdayIndex: Int {
        (((ordinal % 7) + 7) + 3) % 7
    }

    public var weekStart: LocalDay {
        adding(days: -weekdayIndex)
    }
}

/// A run of days, open at the end while it is still going.
public struct DaySpan: Sendable, Codable, Hashable {
    public var from: LocalDay
    public var through: LocalDay?

    public init(from: LocalDay, through: LocalDay? = nil) {
        self.from = from
        self.through = through
    }

    public func contains(_ day: LocalDay) -> Bool {
        day >= from && (through.map { day <= $0 } ?? true)
    }
}

/// Turns instants into a member's own days and back. The only place that touches time zones.
public enum MemberCalendar {
    private static func calendar(_ timeZoneID: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneID) ?? TimeZone(identifier: "UTC")!
        return calendar
    }

    public static func isValid(timeZoneID: String) -> Bool {
        TimeZone(identifier: timeZoneID) != nil
    }

    /// The day `instant` falls on for someone in `timeZoneID`.
    public static func localDay(of instant: Date, timeZoneID: String) -> LocalDay {
        let parts = calendar(timeZoneID).dateComponents([.year, .month, .day], from: instant)
        return LocalDay(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// The first instant of `day` in the zone. Built from noon so a zone whose midnight is skipped by a
    /// clock change still lands on that day's real start.
    public static func startOfDay(_ day: LocalDay, timeZoneID: String) -> Date {
        let calendar = calendar(timeZoneID)
        let noon = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12))
            ?? Date(timeIntervalSince1970: 0)
        return calendar.startOfDay(for: noon)
    }

    public static func endOfDay(_ day: LocalDay, timeZoneID: String) -> Date {
        startOfDay(day.adding(days: 1), timeZoneID: timeZoneID)
    }

    /// The last moment `day` is still current anywhere on Earth (UTC-12 is the latest zone). After this
    /// no member's version of that day can still be open.
    public static func latestEndOfDay(_ day: LocalDay) -> Date {
        endOfDay(day, timeZoneID: "Etc/GMT+12")
    }
}
