import Foundation

/// The span a Wrapped looks back over.
public enum WrappedPeriodKind: String, CaseIterable, Sendable, Codable, Identifiable {
    case week
    case month
    case year

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    /// "this week", "last month".
    public func phrase(offset: Int) -> String {
        switch offset {
        case 0: "this \(rawValue)"
        case -1: "last \(rawValue)"
        default: "\(-offset) \(rawValue)s ago"
        }
    }

    var component: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }
}

/// One concrete week, month or year in a calendar and time zone.
///
/// Boundaries come from the calendar, never from adding 7 * 86 400 seconds, so a daylight-saving
/// change makes a 23- or 25-hour day rather than shifting the edges. A week starts where the rest
/// of the app starts it: the calendar's `firstWeekday`.
public struct WrappedPeriod: Sendable, Hashable {
    public let kind: WrappedPeriodKind
    /// Half-open: the start belongs to the period, the end to the next one.
    public let interval: DateInterval

    public init(kind: WrappedPeriodKind, interval: DateInterval) {
        self.kind = kind
        self.interval = interval
    }

    /// The period containing `date`. `nil` only if the calendar cannot say.
    public static func containing(_ date: Date, kind: WrappedPeriodKind, calendar: Calendar) -> WrappedPeriod? {
        calendar.dateInterval(of: kind.component, for: date).map { WrappedPeriod(kind: kind, interval: $0) }
    }

    /// The period `offset` periods from the one containing `now` (0 this one, -1 the last one).
    public static func relative(_ offset: Int, kind: WrappedPeriodKind, to now: Date, calendar: Calendar) -> WrappedPeriod? {
        guard let anchor = calendar.date(byAdding: kind.component, value: offset, to: now) else { return nil }
        return containing(anchor, kind: kind, calendar: calendar)
    }

    public func contains(_ date: Date) -> Bool {
        interval.start <= date && date < interval.end
    }

    /// True once the period has ended, so nothing more will be added to it.
    public func isOver(at now: Date) -> Bool {
        interval.end <= now
    }

    /// "Nov 29 – Dec 5", "November 2026", "2026".
    public func label(calendar: Calendar) -> String {
        func format(_ style: Date.FormatStyle, _ date: Date) -> String {
            var style = style
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            return date.formatted(style)
        }
        let last = interval.end.addingTimeInterval(-1)
        switch kind {
        case .week:
            let day = Date.FormatStyle().month(.abbreviated).day()
            return "\(format(day, interval.start)) – \(format(day, last))"
        case .month:
            return format(Date.FormatStyle().month(.wide).year(), interval.start)
        case .year:
            return format(Date.FormatStyle().year(), interval.start)
        }
    }
}
