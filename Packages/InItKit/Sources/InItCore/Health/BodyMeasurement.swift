import Foundation

// Body measurements and the units they are shown in.
//
// Everything is stored in SI units (kilograms, centimetres) and converted only for display, so a
// person can switch units without a single stored number changing. Nothing in this file is shared
// with circles, challenges, leaderboards or sponsors.

public enum WeightUnit: String, Sendable, Codable, CaseIterable, Identifiable {
    case kilograms
    case pounds

    public static let poundsPerKilogram = 2.2046226218

    public var id: String {
        rawValue
    }

    public var symbol: String {
        self == .kilograms ? "kg" : "lb"
    }

    public var title: String {
        self == .kilograms ? "Kilograms" : "Pounds"
    }

    public func value(fromKilograms kilograms: Double) -> Double {
        self == .kilograms ? kilograms : kilograms * Self.poundsPerKilogram
    }

    public func kilograms(from value: Double) -> Double {
        self == .kilograms ? value : value / Self.poundsPerKilogram
    }

    /// "72.4 kg", "159.6 lb".
    public func format(kilograms: Double, fractionDigits: Int = 1) -> String {
        "\(number(kilograms: kilograms, fractionDigits: fractionDigits)) \(symbol)"
    }

    /// The number alone, for a field or a chart label.
    public func number(kilograms: Double, fractionDigits: Int = 1) -> String {
        value(fromKilograms: kilograms).formatted(.number.precision(.fractionLength(0 ... fractionDigits)))
    }
}

public enum HeightUnit: String, Sendable, Codable, CaseIterable, Identifiable {
    case centimeters
    case feetAndInches

    public var id: String {
        rawValue
    }

    public var title: String {
        self == .centimeters ? "Centimetres" : "Feet and inches"
    }
}

public struct FeetInches: Sendable, Hashable {
    public var feet: Int
    public var inches: Int

    public init(feet: Int, inches: Int) {
        self.feet = feet
        self.inches = inches
    }
}

public enum BodyUnits {
    public static let centimetersPerInch = 2.54

    /// Whole feet and whole inches, rounded to the nearest inch (5 ft 11.6 in is 6 ft 0 in).
    public static func feetInches(fromCentimeters centimeters: Double) -> FeetInches {
        let total = Int((centimeters / centimetersPerInch).rounded())
        return FeetInches(feet: total / 12, inches: total % 12)
    }

    public static func centimeters(feet: Int, inches: Double) -> Double {
        (Double(feet) * 12 + inches) * centimetersPerInch
    }

    /// "175 cm", "5 ft 9 in".
    public static func formatHeight(centimeters: Double, unit: HeightUnit) -> String {
        switch unit {
        case .centimeters:
            return "\(centimeters.formatted(.number.precision(.fractionLength(0)))) cm"
        case .feetAndInches:
            let value = feetInches(fromCentimeters: centimeters)
            return "\(value.feet) ft \(value.inches) in"
        }
    }

    /// A number typed by a person: accepts a comma as the decimal mark and ignores stray spaces.
    public static func parse(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    /// The units a region most likely expects. Only a starting point; the person chooses.
    public static func defaults(for locale: Locale) -> (weight: WeightUnit, height: HeightUnit) {
        locale.measurementSystem == .us ? (.pounds, .feetAndInches) : (.kilograms, .centimeters)
    }
}

/// Where a body measurement came from. Shown beside every reading.
public enum MeasurementProvenance: Sendable, Codable, Hashable {
    /// Typed in here by the person.
    case manual
    /// Read from Apple Health. `sampleID` is Health's own identifier for the reading.
    case appleHealth(sampleID: String)
    /// Worked out rather than measured. Always labelled as such.
    case estimated

    public var isManual: Bool {
        self == .manual
    }

    public var label: String {
        switch self {
        case .manual: "Entered by you"
        case .appleHealth: "From Apple Health"
        case .estimated: "Estimate"
        }
    }
}

public struct WeightMeasurement: Identifiable, Sendable, Codable, Hashable {
    public let id: UUID
    public let ownerID: UserID
    public var kilograms: Double
    public var measuredAt: Date
    public let provenance: MeasurementProvenance
    public var note: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        ownerID: UserID,
        kilograms: Double,
        measuredAt: Date,
        provenance: MeasurementProvenance = .manual,
        note: String? = nil,
        createdAt: Date,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.ownerID = ownerID
        self.kilograms = kilograms
        self.measuredAt = measuredAt
        self.provenance = provenance
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}

/// Whether the person has said they are an adult. Asked once, only where the answer changes what is
/// safe to offer (a weight target, a calorie estimate).
public enum AgeBand: String, Sendable, Codable, CaseIterable {
    case adult
    case minor
    case undisclosed
}

/// How active a typical week is, for the optional energy estimate. The factors are the standard
/// multipliers used with resting-energy equations.
public enum ActivityLevel: String, Sendable, Codable, CaseIterable, Identifiable {
    case sedentary
    case light
    case moderate
    case active
    case veryActive

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .sedentary: "Mostly sitting"
        case .light: "Lightly active"
        case .moderate: "Moderately active"
        case .active: "Very active"
        case .veryActive: "Extremely active"
        }
    }

    public var detail: String {
        switch self {
        case .sedentary: "Little planned exercise."
        case .light: "Light exercise 1 to 3 days a week."
        case .moderate: "Moderate exercise 3 to 5 days a week."
        case .active: "Hard exercise 6 to 7 days a week."
        case .veryActive: "A physical job or training twice a day."
        }
    }

    public var factor: Double {
        switch self {
        case .sedentary: 1.2
        case .light: 1.375
        case .moderate: 1.55
        case .active: 1.725
        case .veryActive: 1.9
        }
    }
}

/// The term the resting-energy equation needs. Optional: without it the estimate uses the midpoint.
public enum EstimateSex: String, Sendable, Codable, CaseIterable, Identifiable {
    case female
    case male
    case unspecified

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .female: "Female"
        case .male: "Male"
        case .unspecified: "Prefer not to say"
        }
    }
}

/// Optional, private facts a person chose to give. Every field can be left empty, and none of it
/// leaves the device unless private health sync is explicitly set up.
public struct HealthProfile: Sendable, Codable, Hashable {
    public var weightUnit: WeightUnit
    public var heightUnit: HeightUnit
    public var heightCentimeters: Double?
    public var heightProvenance: MeasurementProvenance?
    public var importsBodyMeasurements: Bool?
    public var ageBand: AgeBand?
    /// Only asked for when the person wants a personalised energy estimate.
    public var birthYear: Int?
    public var activityLevel: ActivityLevel?
    public var sex: EstimateSex?
    public var updatedAt: Date?

    public init(
        weightUnit: WeightUnit = .kilograms,
        heightUnit: HeightUnit = .centimeters,
        heightCentimeters: Double? = nil,
        heightProvenance: MeasurementProvenance? = nil,
        ageBand: AgeBand? = nil,
        birthYear: Int? = nil,
        activityLevel: ActivityLevel? = nil,
        sex: EstimateSex? = nil,
        updatedAt: Date? = nil
    ) {
        self.weightUnit = weightUnit
        self.heightUnit = heightUnit
        self.heightCentimeters = heightCentimeters
        self.heightProvenance = heightProvenance
        self.ageBand = ageBand
        self.birthYear = birthYear
        self.activityLevel = activityLevel
        self.sex = sex
        self.updatedAt = updatedAt
    }

    /// Age from the birth year alone: the age reached this calendar year. Someone whose birthday is
    /// still to come is a year younger, which is why being an adult is asked, not worked out.
    public func age(asOf now: Date, calendar: Calendar) -> Int? {
        guard let birthYear else { return nil }
        return calendar.component(.year, from: now) - birthYear
    }

    /// True only when the person said they are an adult and nothing they entered says otherwise.
    public func isConfirmedAdult(asOf now: Date, calendar: Calendar) -> Bool {
        guard ageBand == .adult else { return false }
        if let age = age(asOf: now, calendar: calendar), age < 18 {
            return false
        }
        return true
    }
}
