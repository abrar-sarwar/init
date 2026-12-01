import Foundation

/// Units a target can be entered and shown in, with exact conversion between those of one kind.
///
/// Stored targets stay as they always were: distance goals keep the unit label they were made with
/// (`.quantity("km")`) and durations stay in seconds. This only converts between them and what the
/// person finds natural to type.
public enum TargetUnit: String, CaseIterable, Sendable, Hashable, Identifiable {
    case meters
    case kilometers
    case miles
    case minutes
    case hours

    public var id: String {
        rawValue
    }

    public enum Dimension: Sendable {
        case distance
        case time
    }

    public var dimension: Dimension {
        switch self {
        case .meters, .kilometers, .miles: .distance
        case .minutes, .hours: .time
        }
    }

    /// How many base units (meters, or seconds) make one of these.
    public var baseFactor: Double {
        switch self {
        case .meters: 1
        case .kilometers: 1000
        case .miles: 1609.344
        case .minutes: 60
        case .hours: 3600
        }
    }

    /// The label stored on a quantity goal and shown beside the number.
    public var label: String {
        switch self {
        case .meters: "m"
        case .kilometers: "km"
        case .miles: "mi"
        case .minutes: "minutes"
        case .hours: "hours"
        }
    }

    public var title: String {
        switch self {
        case .meters: "Meters"
        case .kilometers: "Kilometers"
        case .miles: "Miles"
        case .minutes: "Minutes"
        case .hours: "Hours"
        }
    }

    public static func distanceUnit(forLabel label: String) -> TargetUnit? {
        let lowered = label.lowercased().trimmingCharacters(in: .whitespaces)
        if lowered.hasPrefix("km") || lowered.hasPrefix("kilomet") {
            return .kilometers
        }
        if lowered.hasPrefix("mi") {
            return .miles
        }
        if lowered == "m" || lowered.hasPrefix("meter") || lowered.hasPrefix("metre") {
            return .meters
        }
        return nil
    }

    /// The units that can stand in for this one.
    public var siblings: [TargetUnit] {
        TargetUnit.allCases.filter { $0.dimension == dimension }
    }

    /// `value` expressed in `unit`, or `nil` when the two measure different things.
    public func convert(_ value: Double, to unit: TargetUnit) -> Double? {
        guard dimension == unit.dimension else { return nil }
        return value * baseFactor / unit.baseFactor
    }

    /// A round figure for showing: up to two decimals, no trailing zeros.
    public static func display(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return rounded.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(rounded)) : String(rounded)
    }
}

public extension GoalTarget {
    /// The target restated in another distance unit ("5 km" in miles). `nil` unless this is a
    /// distance goal and `unit` is a distance. Entries already recorded keep their own numbers; this
    /// is for editing a goal that has not been logged against, or for showing both.
    func converted(to unit: TargetUnit) -> GoalTarget? {
        guard case let .quantity(label) = metric, let current = TargetUnit.distanceUnit(forLabel: label),
              let converted = current.convert(value, to: unit), converted > 0 else { return nil }
        return GoalTarget(metric: .quantity(unitLabel: unit.label), value: converted, cadence: cadence, bound: bound)
    }

    /// The same target in `unit` for display, without changing it.
    func value(in unit: TargetUnit) -> Double? {
        switch metric {
        case .duration: TargetUnit.minutes.convert(value / 60, to: unit)
        case let .quantity(label): TargetUnit.distanceUnit(forLabel: label)?.convert(value, to: unit)
        default: nil
        }
    }
}
