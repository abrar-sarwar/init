import Foundation

// Optional, private nutrition tracking.
//
// Nothing here is shared with circles, challenges, leaderboards or sponsors, and none of it is a
// score. A day with nothing logged is a day with nothing logged: it is never read as zero eaten.
// The energy target is whatever the person set; it is not moved by exercise or by anything else.

public enum MealKind: String, Sendable, Codable, CaseIterable, Identifiable {
    case breakfast
    case lunch
    case dinner
    case snack
    case drink
    /// A meal the person names themselves ("Post-run", "Second breakfast").
    case custom

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .breakfast: "Breakfast"
        case .lunch: "Lunch"
        case .dinner: "Dinner"
        case .snack: "Snack"
        case .drink: "Drink"
        case .custom: "Custom"
        }
    }

    public var symbolName: String {
        switch self {
        case .breakfast: "sunrise"
        case .lunch: "fork.knife"
        case .dinner: "moon.stars"
        case .snack: "carrot"
        case .drink: "drop"
        case .custom: "square.and.pencil"
        }
    }

    /// The meal a time of day most likely belongs to, to save a tap when logging.
    public static func suggested(at date: Date, calendar: Calendar) -> MealKind {
        switch calendar.component(.hour, from: date) {
        case 4 ..< 11: .breakfast
        case 11 ..< 15: .lunch
        case 17 ..< 22: .dinner
        default: .snack
        }
    }
}

/// Where a record came from. It decides how duplicates are recognised and whether it can be edited here.
public enum NutritionProvenance: Sendable, Codable, Hashable {
    /// Typed in here.
    case manual
    /// Read from Apple Health. `sampleID` is Health's own identifier for the record.
    case appleHealth(sampleID: String)

    public var isManual: Bool {
        self == .manual
    }

    public var label: String {
        switch self {
        case .manual: "Logged by you"
        case .appleHealth: "From Apple Health"
        }
    }
}

public struct NutritionEntry: Identifiable, Sendable, Codable, Hashable {
    public let id: UUID
    public let ownerID: UserID
    public var name: String
    public var meal: MealKind
    /// Dietary energy in kilocalories. `nil` when the record doesn't say.
    public var energyKilocalories: Double?
    public var proteinGrams: Double?
    public var carbohydrateGrams: Double?
    public var fatGrams: Double?
    public var waterMilliliters: Double?
    public var consumedAt: Date
    public let provenance: NutritionProvenance
    public let createdAt: Date
    public var updatedAt: Date
    /// "1 bowl", "200 g". Free text: it is a note for the person, not something that is calculated with.
    public var servingSize: String?
    public var notes: String?
    /// A photo kept with the record. Stays on the device.
    public var photoURL: URL?
    /// The person's own name for a `.custom` meal.
    public var customMealName: String?
    /// True when the amounts were estimated rather than entered or measured. Shown as an estimate
    /// wherever the record appears, and always editable.
    public var isEstimate: Bool?
    /// The record this one was duplicated from. A deliberate copy is never mistaken for a repeated tap.
    public var copiedFromID: UUID?

    public init(
        id: UUID = UUID(),
        ownerID: UserID,
        name: String,
        meal: MealKind,
        energyKilocalories: Double? = nil,
        proteinGrams: Double? = nil,
        carbohydrateGrams: Double? = nil,
        fatGrams: Double? = nil,
        waterMilliliters: Double? = nil,
        consumedAt: Date,
        provenance: NutritionProvenance = .manual,
        createdAt: Date,
        updatedAt: Date? = nil,
        servingSize: String? = nil,
        notes: String? = nil,
        photoURL: URL? = nil,
        customMealName: String? = nil,
        isEstimate: Bool? = nil,
        copiedFromID: UUID? = nil
    ) {
        self.id = id
        self.ownerID = ownerID
        self.name = name
        self.meal = meal
        self.energyKilocalories = energyKilocalories
        self.proteinGrams = proteinGrams
        self.carbohydrateGrams = carbohydrateGrams
        self.fatGrams = fatGrams
        self.waterMilliliters = waterMilliliters
        self.consumedAt = consumedAt
        self.provenance = provenance
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.servingSize = servingSize
        self.notes = notes
        self.photoURL = photoURL
        self.customMealName = customMealName
        self.isEstimate = isEstimate
        self.copiedFromID = copiedFromID
    }

    /// Any amount at all.
    public var hasAmounts: Bool {
        [energyKilocalories, proteinGrams, carbohydrateGrams, fatGrams, waterMilliliters].contains { ($0 ?? 0) > 0 }
    }

    /// A record needs something in it, but no particular thing: a name alone is a meal worth
    /// remembering, and so is an amount with no name.
    public var hasContent: Bool {
        hasAmounts || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || photoURL != nil
    }

    /// What to call the meal in a list: its own name, else the name of the meal it belongs to.
    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? mealTitle : trimmed
    }

    /// "Breakfast", or the person's own name for a custom meal.
    public var mealTitle: String {
        let custom = customMealName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return meal == .custom && !custom.isEmpty ? custom : meal.title
    }
}

/// Daily amounts the person chose to aim for. Every part is optional.
public struct NutritionTarget: Sendable, Codable, Hashable {
    public var energyKilocalories: Double?
    public var proteinGrams: Double?
    public var carbohydrateGrams: Double?
    public var fatGrams: Double?
    public var waterMilliliters: Double?

    public init(
        energyKilocalories: Double? = nil,
        proteinGrams: Double? = nil,
        carbohydrateGrams: Double? = nil,
        fatGrams: Double? = nil,
        waterMilliliters: Double? = nil
    ) {
        self.energyKilocalories = energyKilocalories
        self.proteinGrams = proteinGrams
        self.carbohydrateGrams = carbohydrateGrams
        self.fatGrams = fatGrams
        self.waterMilliliters = waterMilliliters
    }

    public var isEmpty: Bool {
        energyKilocalories == nil && proteinGrams == nil && carbohydrateGrams == nil && fatGrams == nil && waterMilliliters == nil
    }
}

/// One day of records, added up. Each total is `nil` until a record supplies that measure.
public struct NutritionDay: Sendable, Hashable {
    public let day: DateInterval
    public let entries: [NutritionEntry]
    public let target: NutritionTarget?

    public var energyConsumed: Double? {
        total(\.energyKilocalories)
    }

    public var protein: Double? {
        total(\.proteinGrams)
    }

    public var water: Double? {
        total(\.waterMilliliters)
    }

    /// Target minus what was logged. Negative when over. `nil` without a target, and `nil` when
    /// nothing with energy has been logged: an empty day has no "remaining" to report.
    public var energyRemaining: Double? {
        guard let target = target?.energyKilocalories, let consumed = energyConsumed else { return nil }
        return target - consumed
    }

    private func total(_ measure: KeyPath<NutritionEntry, Double?>) -> Double? {
        let values = entries.compactMap { $0[keyPath: measure] }
        return values.isEmpty ? nil : values.reduce(0, +)
    }
}

public enum NutritionError: Error, Sendable, Hashable, LocalizedError {
    case empty
    case invalidAmount
    case duplicate
    case notEditable
    case notFound

    public var errorDescription: String? {
        switch self {
        case .empty: "Add a name or an amount so there is something to log."
        case .invalidAmount: "Amounts can't be negative, and that one looks too large to be right."
        case .duplicate: "That looks the same as something you just logged, so it wasn't added twice."
        case .notEditable: "Records from Apple Health are changed in the Health app."
        case .notFound: "That record is no longer there."
        }
    }
}

/// The rules, with no storage attached.
public enum NutritionLedger {
    /// Two manual records this close together with the same contents are the same tap twice.
    public static let duplicateWindow: TimeInterval = 120
    static let largestPlausible = (energy: 20_000.0, protein: 1000.0, carbohydrate: 3000.0, fat: 1500.0, water: 20_000.0)

    public static func day(containing date: Date, entries: [NutritionEntry], target: NutritionTarget?, calendar: Calendar) -> NutritionDay {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let interval = DateInterval(start: start, end: end)
        let inDay = entries.filter { $0.consumedAt >= start && $0.consumedAt < end }.sorted { $0.consumedAt < $1.consumedAt }
        return NutritionDay(day: interval, entries: inDay, target: target)
    }

    public static func validate(_ entry: NutritionEntry) throws {
        let checks: [(Double?, Double)] = [
            (entry.energyKilocalories, largestPlausible.energy),
            (entry.proteinGrams, largestPlausible.protein),
            (entry.carbohydrateGrams, largestPlausible.carbohydrate),
            (entry.fatGrams, largestPlausible.fat),
            (entry.waterMilliliters, largestPlausible.water),
        ]
        for (value, limit) in checks {
            if let value, value < 0 || value > limit || !value.isFinite {
                throw NutritionError.invalidAmount
            }
        }
        guard entry.hasContent else { throw NutritionError.empty }
    }

    /// An existing record that `candidate` repeats: the same Health sample, or the same manual
    /// contents logged within `duplicateWindow` of each other. Editing a record is never a duplicate of itself.
    public static func duplicate(of candidate: NutritionEntry, in existing: [NutritionEntry]) -> NutritionEntry? {
        // "Log this again" is something the person asked for, not a slip of the finger.
        guard candidate.copiedFromID == nil else { return nil }
        return existing.first { other in
            guard other.id != candidate.id, other.ownerID == candidate.ownerID else { return false }
            switch (candidate.provenance, other.provenance) {
            case let (.appleHealth(a), .appleHealth(b)):
                return a == b
            case (.manual, .manual):
                return normalized(other.name) == normalized(candidate.name) && other.meal == candidate.meal
                    && other.energyKilocalories == candidate.energyKilocalories && other.proteinGrams == candidate.proteinGrams
                    && other.carbohydrateGrams == candidate.carbohydrateGrams && other.fatGrams == candidate.fatGrams
                    && other.waterMilliliters == candidate.waterMilliliters
                    && abs(other.consumedAt.timeIntervalSince(candidate.consumedAt)) <= duplicateWindow
                    && abs(other.createdAt.timeIntervalSince(candidate.createdAt)) <= duplicateWindow
            default:
                // A meal typed here and a Health record of unknown origin can't be told apart reliably.
                return false
            }
        }
    }

    private static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Meal records and targets, kept per account on the device.
public protocol NutritionRepository: Sendable {
    func entries(for user: UserID, in interval: DateInterval) async -> [NutritionEntry]
    /// Adds a record, or replaces the one with the same id. Refuses an exact repeat of a recent manual record.
    func save(_ entry: NutritionEntry) async throws
    func delete(id: UUID, owner: UserID) async throws
    func target(for user: UserID) async -> NutritionTarget?
    func setTarget(_ target: NutritionTarget?, for user: UserID) async
    /// Adds records read from Apple Health that are not already here. Returns how many were new.
    func importHealthRecords(_ entries: [NutritionEntry], for user: UserID) async -> Int
    /// Whether the person has turned nutrition on (set a target or logged anything).
    func isInUse(by user: UserID) async -> Bool
    /// The person's choices about what nutrition tracks. Defaults until they change something.
    func settings(for user: UserID) async -> NutritionSettings
    func setSettings(_ settings: NutritionSettings, for user: UserID) async
    /// Meals saved to log again, most used first.
    func savedMeals(for user: UserID) async -> [SavedMeal]
    /// Adds a saved meal, or replaces the one with the same id.
    func save(_ meal: SavedMeal) async
    func deleteSavedMeal(id: UUID, owner: UserID) async
}

/// Reads dietary records from Apple Health, behind its own permission. Never requested with the
/// activity types: asking for nutrition is a separate, explained step.
///
/// Permission is purpose-specific: a goal about water asks for water only. The whole nutrition
/// screen is the one place that asks for every measure.
public protocol NutritionHealthReading: Sendable {
    /// Status for every measure (the nutrition screen's own request).
    func authorization() async -> TrackingAuthorization
    func requestAuthorization() async -> TrackingAuthorization
    /// Status and request for just these measures, and no others.
    func authorization(for measures: Set<NutritionMeasure>) async -> TrackingAuthorization
    func requestAuthorization(for measures: Set<NutritionMeasure>) async -> TrackingAuthorization
    func records(for user: UserID, in interval: DateInterval, now: Date) async throws -> [NutritionEntry]
    /// Records limited to these measures. Nothing else is read.
    func records(for user: UserID, measures: Set<NutritionMeasure>, in interval: DateInterval, now: Date) async throws -> [NutritionEntry]
}

public extension NutritionHealthReading {
    func authorization(for measures: Set<NutritionMeasure>) async -> TrackingAuthorization {
        await authorization()
    }

    func requestAuthorization(for measures: Set<NutritionMeasure>) async -> TrackingAuthorization {
        await requestAuthorization()
    }

    func records(for user: UserID, measures: Set<NutritionMeasure>, in interval: DateInterval, now: Date) async throws -> [NutritionEntry] {
        try await records(for: user, in: interval, now: now)
    }
}

/// One thing dietary records can say. Each maps to exactly one Apple Health type.
public enum NutritionMeasure: String, CaseIterable, Sendable, Codable, Hashable {
    case energy
    case protein
    case carbohydrate
    case fat
    case water
}

/// Storage shape shared by the on-device and in-memory stores.
public struct NutritionBook: Sendable, Codable, Hashable {
    public var entries: [NutritionEntry] = []
    public var targets: [String: NutritionTarget] = [:]
    /// Optional so files written before these existed still read.
    public var settings: [String: NutritionSettings]?
    public var savedMeals: [SavedMeal]?

    public init() {}

    public func entries(for user: UserID, in interval: DateInterval) -> [NutritionEntry] {
        entries.filter { $0.ownerID == user && $0.consumedAt >= interval.start && $0.consumedAt < interval.end }
            .sorted { $0.consumedAt > $1.consumedAt }
    }

    public mutating func save(_ entry: NutritionEntry) throws {
        try NutritionLedger.validate(entry)
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            guard entries[index].ownerID == entry.ownerID else { throw NutritionError.notFound }
            guard entries[index].provenance.isManual else { throw NutritionError.notEditable }
            entries[index] = entry
            return
        }
        guard NutritionLedger.duplicate(of: entry, in: entries) == nil else { throw NutritionError.duplicate }
        entries.append(entry)
    }

    public mutating func delete(id: UUID, owner: UserID) throws {
        guard let index = entries.firstIndex(where: { $0.id == id && $0.ownerID == owner }) else { throw NutritionError.notFound }
        entries.remove(at: index)
    }

    public mutating func importHealthRecords(_ incoming: [NutritionEntry], for user: UserID) -> Int {
        var added = 0
        for entry in incoming where entry.ownerID == user && !entry.provenance.isManual && entry.hasContent {
            // The same Health sample, or a record handed over again under the id it already has.
            guard !entries.contains(where: { $0.id == entry.id }),
                  NutritionLedger.duplicate(of: entry, in: entries) == nil else { continue }
            entries.append(entry)
            added += 1
        }
        return added
    }

    public func isInUse(by user: UserID) -> Bool {
        !(targets[user.description]?.isEmpty ?? true) || entries.contains { $0.ownerID == user }
            || settings?[user.description]?.isEnabled == true
    }
}
