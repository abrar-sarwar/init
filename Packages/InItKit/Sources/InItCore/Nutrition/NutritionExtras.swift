import Foundation

// The parts of nutrition tracking that sit around the meal record: what a person chose to track,
// meals saved to log again, the day broken down by meal and by source, and the optional energy
// estimate. As everywhere in nutrition, nothing here is shared, scored or moved by exercise.

/// How an energy target was arrived at, so the screen can say which.
public enum EnergyTargetBasis: String, Sendable, Codable {
    /// The person typed it.
    case manual
    /// The person accepted (and may have edited) a personalised estimate.
    case estimate
}

public struct NutritionSettings: Sendable, Codable, Hashable {
    /// The person switched nutrition tracking on. Never set on their behalf.
    public var isEnabled: Bool
    /// Calories are counted and shown. Off keeps meals, protein, water and everything else.
    public var tracksCalories: Bool
    /// Records read from Apple Health count toward the day's totals. Off when the same food is
    /// already being logged here, so it is not counted twice.
    public var includesHealthRecords: Bool
    public var energyTargetBasis: EnergyTargetBasis?

    public init(
        isEnabled: Bool = false,
        tracksCalories: Bool = true,
        includesHealthRecords: Bool = true,
        energyTargetBasis: EnergyTargetBasis? = nil
    ) {
        self.isEnabled = isEnabled
        self.tracksCalories = tracksCalories
        self.includesHealthRecords = includesHealthRecords
        self.energyTargetBasis = energyTargetBasis
    }
}

/// A meal kept to log again with one tap. Every amount is whatever the person entered; nothing is filled in.
public struct SavedMeal: Identifiable, Sendable, Codable, Hashable {
    public let id: UUID
    public let ownerID: UserID
    public var name: String
    public var meal: MealKind
    public var customMealName: String?
    public var servingSize: String?
    public var energyKilocalories: Double?
    public var proteinGrams: Double?
    public var carbohydrateGrams: Double?
    public var fatGrams: Double?
    public var waterMilliliters: Double?
    public var timesLogged: Int
    public var lastLoggedAt: Date?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        ownerID: UserID,
        name: String,
        meal: MealKind,
        customMealName: String? = nil,
        servingSize: String? = nil,
        energyKilocalories: Double? = nil,
        proteinGrams: Double? = nil,
        carbohydrateGrams: Double? = nil,
        fatGrams: Double? = nil,
        waterMilliliters: Double? = nil,
        timesLogged: Int = 0,
        lastLoggedAt: Date? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.ownerID = ownerID
        self.name = name
        self.meal = meal
        self.customMealName = customMealName
        self.servingSize = servingSize
        self.energyKilocalories = energyKilocalories
        self.proteinGrams = proteinGrams
        self.carbohydrateGrams = carbohydrateGrams
        self.fatGrams = fatGrams
        self.waterMilliliters = waterMilliliters
        self.timesLogged = timesLogged
        self.lastLoggedAt = lastLoggedAt
        self.createdAt = createdAt
    }

    /// A saved meal made from a record the person logged.
    public init(from entry: NutritionEntry, now: Date) {
        self.init(
            ownerID: entry.ownerID, name: entry.displayName, meal: entry.meal, customMealName: entry.customMealName,
            servingSize: entry.servingSize, energyKilocalories: entry.energyKilocalories, proteinGrams: entry.proteinGrams,
            carbohydrateGrams: entry.carbohydrateGrams, fatGrams: entry.fatGrams, waterMilliliters: entry.waterMilliliters,
            createdAt: now
        )
    }

    /// A new record of this meal, eaten at `date`.
    public func entry(at date: Date, now: Date) -> NutritionEntry {
        NutritionEntry(
            ownerID: ownerID, name: name, meal: meal, energyKilocalories: energyKilocalories, proteinGrams: proteinGrams,
            carbohydrateGrams: carbohydrateGrams, fatGrams: fatGrams, waterMilliliters: waterMilliliters, consumedAt: date,
            createdAt: now, servingSize: servingSize, customMealName: customMealName, copiedFromID: id
        )
    }
}

public extension NutritionEntry {
    /// A copy to log again: the same contents as a new manual record at a new time. A record that
    /// came from Apple Health becomes the person's own when they copy it.
    func duplicated(at date: Date, now: Date) -> NutritionEntry {
        NutritionEntry(
            ownerID: ownerID, name: name, meal: meal, energyKilocalories: energyKilocalories, proteinGrams: proteinGrams,
            carbohydrateGrams: carbohydrateGrams, fatGrams: fatGrams, waterMilliliters: waterMilliliters, consumedAt: date,
            createdAt: now, servingSize: servingSize, notes: notes, photoURL: photoURL, customMealName: customMealName,
            isEstimate: isEstimate, copiedFromID: id
        )
    }
}

/// The records of one meal within a day.
public struct MealGroup: Identifiable, Sendable, Hashable {
    public let kind: MealKind
    /// "Breakfast", or the person's own name for a custom meal.
    public let title: String
    public let entries: [NutritionEntry]

    public var id: String {
        "\(kind.rawValue)|\(title)"
    }

    /// `nil` when none of the records says how much energy.
    public var energy: Double? {
        let values = entries.compactMap(\.energyKilocalories)
        return values.isEmpty ? nil : values.reduce(0, +)
    }
}

public extension NutritionDay {
    var carbohydrates: Double? {
        sum(\.carbohydrateGrams)
    }

    var fat: Double? {
        sum(\.fatGrams)
    }

    /// The day's records by meal, in the order a day runs. Custom meals keep their own names.
    var meals: [MealGroup] {
        var order: [String] = []
        var groups: [String: MealGroup] = [:]
        for kind in MealKind.allCases {
            for entry in entries where entry.meal == kind {
                let title = entry.mealTitle
                let key = "\(kind.rawValue)|\(title)"
                if let existing = groups[key] {
                    groups[key] = MealGroup(kind: kind, title: title, entries: existing.entries + [entry])
                } else {
                    order.append(key)
                    groups[key] = MealGroup(kind: kind, title: title, entries: [entry])
                }
            }
        }
        return order.compactMap { groups[$0] }
    }

    /// Energy from records the person typed here, and from Apple Health. Either is `nil` when no
    /// record of that kind carries energy.
    var energyLoggedHere: Double? {
        let values = entries.filter(\.provenance.isManual).compactMap(\.energyKilocalories)
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    var energyFromHealth: Double? {
        let values = entries.filter { !$0.provenance.isManual }.compactMap(\.energyKilocalories)
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    /// Energy arrived both ways on the same day, so the same food may be in the total twice.
    /// The app can't tell; it says so and lets the person choose.
    var mayCountTwice: Bool {
        energyLoggedHere != nil && energyFromHealth != nil
    }

    /// True when any record that day is an estimate.
    var includesEstimates: Bool {
        entries.contains { $0.isEstimate == true }
    }

    /// The same day with Apple Health records left out of the totals.
    func excludingHealthRecords() -> NutritionDay {
        NutritionDay(day: day, entries: entries.filter(\.provenance.isManual), target: target)
    }

    /// The same day with the calorie target taken away, for someone who doesn't track calories.
    func withoutEnergyTarget() -> NutritionDay {
        var adjusted = target
        adjusted?.energyKilocalories = nil
        return NutritionDay(day: day, entries: entries, target: adjusted)
    }

    private func sum(_ measure: KeyPath<NutritionEntry, Double?>) -> Double? {
        let values = entries.compactMap { $0[keyPath: measure] }
        return values.isEmpty ? nil : values.reduce(0, +)
    }
}

public extension NutritionLedger {
    /// The day as the person chose to see it: with or without Apple Health records in the totals,
    /// with or without a calorie target.
    static func day(
        containing date: Date,
        entries: [NutritionEntry],
        target: NutritionTarget?,
        settings: NutritionSettings,
        calendar: Calendar
    ) -> NutritionDay {
        var result = day(containing: date, entries: entries, target: target, calendar: calendar)
        if !settings.includesHealthRecords {
            result = result.excludingHealthRecords()
        }
        if !settings.tracksCalories {
            result = result.withoutEnergyTarget()
        }
        return result
    }
}

public extension NutritionBook {
    func settings(for user: UserID) -> NutritionSettings {
        settings?[user.description] ?? NutritionSettings()
    }

    mutating func setSettings(_ value: NutritionSettings, for user: UserID) {
        var all = settings ?? [:]
        all[user.description] = value
        settings = all
    }

    /// Most used first, then most recently used.
    func savedMeals(for user: UserID) -> [SavedMeal] {
        (savedMeals ?? []).filter { $0.ownerID == user }.sorted {
            ($0.timesLogged, $0.lastLoggedAt ?? $0.createdAt, $1.name) > ($1.timesLogged, $1.lastLoggedAt ?? $1.createdAt, $0.name)
        }
    }

    mutating func save(_ meal: SavedMeal) {
        var all = savedMeals ?? []
        if let index = all.firstIndex(where: { $0.id == meal.id }) {
            guard all[index].ownerID == meal.ownerID else { return }
            all[index] = meal
        } else {
            all.append(meal)
        }
        savedMeals = all
    }

    mutating func deleteSavedMeal(id: UUID, owner: UserID) {
        savedMeals?.removeAll { $0.id == id && $0.ownerID == owner }
    }
}

// MARK: - Energy estimate

/// A personalised starting point for a daily energy target, for adults who ask for one.
///
/// Method: resting energy from the Mifflin-St Jeor equation (Mifflin et al., 1990),
/// `10 x kg + 6.25 x cm - 5 x age + s`, where `s` is +5 for male, -161 for female and the midpoint
/// when not given; multiplied by a standard activity factor to estimate maintenance. A weight-loss
/// suggestion takes off at most 500 kcal or a fifth of maintenance, whichever is smaller, and never
/// goes below resting energy or a fixed floor. A weight-gain suggestion adds at most 300 kcal or a
/// tenth. The result is rounded to the nearest 50 and is only ever offered, never applied.
public struct EnergyEstimate: Sendable, Hashable {
    public let restingKilocalories: Double
    public let maintenanceKilocalories: Double
    public let suggestedKilocalories: Double
    public let direction: WeightDirection
    /// The equation's sex term was not given, so the midpoint of the two was used.
    public let usedMidpoint: Bool

    public static let method = "Mifflin-St Jeor equation with a standard activity multiplier"

    public static let limitations = [
        "This comes from a formula built on averages, not from measuring you. Real needs often differ by 10% or more.",
        "It knows nothing about medical conditions, medication, pregnancy or breastfeeding.",
        "It does not change when you exercise, and nothing here adds calories back for a workout.",
        "It is a starting point you can change at any time, not a prescription. A doctor or dietitian can give advice that fits you.",
    ]
}

public enum EnergyEstimateUnavailable: Error, Sendable, Hashable, LocalizedError {
    case adultsOnly
    case missingHeight
    case missingWeight
    case missingAge
    case missingActivity
    case outOfRange

    public var errorDescription: String? {
        switch self {
        case .adultsOnly: "Estimates are only offered to adults. You can still set a target yourself, or track without one."
        case .missingHeight: "Add your height to get an estimate."
        case .missingWeight: "Add your current weight to get an estimate."
        case .missingAge: "Add your birth year to get an estimate."
        case .missingActivity: "Choose how active a typical week is to get an estimate."
        case .outOfRange: "Those details are outside what the formula covers, so there is no estimate. You can set a target yourself."
        }
    }
}

public enum EnergyEstimator {
    public static let largestDeficit = 500.0
    public static let largestDeficitFraction = 0.2
    public static let largestSurplus = 300.0
    public static let largestSurplusFraction = 0.1
    /// Never suggested below this, whatever the arithmetic says.
    static func floor(for sex: EstimateSex?) -> Double {
        sex == .female ? 1200 : 1500
    }

    /// Ages the equation was validated for.
    static let ages = 18 ... 90

    public static func estimate(
        profile: HealthProfile,
        kilograms: Double?,
        direction: WeightDirection,
        now: Date,
        calendar: Calendar
    ) -> Result<EnergyEstimate, EnergyEstimateUnavailable> {
        guard profile.isConfirmedAdult(asOf: now, calendar: calendar) else { return .failure(.adultsOnly) }
        guard let age = profile.age(asOf: now, calendar: calendar) else { return .failure(.missingAge) }
        guard let height = profile.heightCentimeters else { return .failure(.missingHeight) }
        guard let kilograms else { return .failure(.missingWeight) }
        guard let activity = profile.activityLevel else { return .failure(.missingActivity) }
        guard ages.contains(age), WeightPlanRules.plausibleKilograms.contains(kilograms),
              WeightPlanRules.plausibleCentimeters.contains(height) else { return .failure(.outOfRange) }
        let term: Double = switch profile.sex {
        case .male: 5
        case .female: -161
        case .unspecified, nil: -78
        }
        let resting = 10 * kilograms + 6.25 * height - 5 * Double(age) + term
        let maintenance = resting * activity.factor
        let raw: Double
        switch direction {
        case .maintain:
            raw = maintenance
        case .lose:
            let lowest = max(resting, floor(for: profile.sex))
            raw = max(min(maintenance, lowest), maintenance - min(largestDeficit, maintenance * largestDeficitFraction))
        case .gain:
            raw = maintenance + min(largestSurplus, maintenance * largestSurplusFraction)
        }
        return .success(EnergyEstimate(
            restingKilocalories: resting,
            maintenanceKilocalories: maintenance,
            suggestedKilocalories: (raw / 50).rounded() * 50,
            direction: direction,
            usedMidpoint: profile.sex == nil || profile.sex == .unspecified
        ))
    }
}
