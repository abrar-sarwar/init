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
        }
    }

    public var symbolName: String {
        switch self {
        case .breakfast: "sunrise"
        case .lunch: "fork.knife"
        case .dinner: "moon.stars"
        case .snack: "carrot"
        case .drink: "drop"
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
    public var waterMilliliters: Double?
    public var consumedAt: Date
    public let provenance: NutritionProvenance
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        ownerID: UserID,
        name: String,
        meal: MealKind,
        energyKilocalories: Double? = nil,
        proteinGrams: Double? = nil,
        waterMilliliters: Double? = nil,
        consumedAt: Date,
        provenance: NutritionProvenance = .manual,
        createdAt: Date,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.ownerID = ownerID
        self.name = name
        self.meal = meal
        self.energyKilocalories = energyKilocalories
        self.proteinGrams = proteinGrams
        self.waterMilliliters = waterMilliliters
        self.consumedAt = consumedAt
        self.provenance = provenance
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    /// A record that says nothing measurable is not worth keeping.
    public var hasContent: Bool {
        [energyKilocalories, proteinGrams, waterMilliliters].contains { ($0 ?? 0) > 0 }
    }
}

/// Daily amounts the person chose to aim for. Every part is optional.
public struct NutritionTarget: Sendable, Codable, Hashable {
    public var energyKilocalories: Double?
    public var proteinGrams: Double?
    public var waterMilliliters: Double?

    public init(energyKilocalories: Double? = nil, proteinGrams: Double? = nil, waterMilliliters: Double? = nil) {
        self.energyKilocalories = energyKilocalories
        self.proteinGrams = proteinGrams
        self.waterMilliliters = waterMilliliters
    }

    public var isEmpty: Bool {
        energyKilocalories == nil && proteinGrams == nil && waterMilliliters == nil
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
        case .empty: "Add calories, protein or water so there is something to log."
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
    static let largestPlausible = (energy: 20_000.0, protein: 1000.0, water: 20_000.0)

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
        existing.first { other in
            guard other.id != candidate.id, other.ownerID == candidate.ownerID else { return false }
            switch (candidate.provenance, other.provenance) {
            case let (.appleHealth(a), .appleHealth(b)):
                return a == b
            case (.manual, .manual):
                return normalized(other.name) == normalized(candidate.name) && other.meal == candidate.meal
                    && other.energyKilocalories == candidate.energyKilocalories && other.proteinGrams == candidate.proteinGrams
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
}

/// Reads dietary records from Apple Health, behind its own permission. Never requested with the
/// activity types: asking for nutrition is a separate, explained step.
public protocol NutritionHealthReading: Sendable {
    func authorization() async -> TrackingAuthorization
    func requestAuthorization() async -> TrackingAuthorization
    func records(for user: UserID, in interval: DateInterval, now: Date) async throws -> [NutritionEntry]
}

/// Storage shape shared by the on-device and in-memory stores.
public struct NutritionBook: Sendable, Codable, Hashable {
    public var entries: [NutritionEntry] = []
    public var targets: [String: NutritionTarget] = [:]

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
    }
}
