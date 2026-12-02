import Foundation
import InItCore
import Observation

/// Amounts as people type them. A blank field and a zero both mean "not stated".
enum AmountText {
    enum Parsed: Equatable {
        case blank
        case value(Double)
        case invalid
    }

    /// A decimal pad types the locale's own separator, so a comma is a decimal point where the
    /// locale says so and a thousands separator everywhere else.
    static func parse(_ text: String, decimalSeparator: String = Locale.autoupdatingCurrent.decimalSeparator ?? ".") -> Parsed {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .blank }
        let normalized = decimalSeparator == ","
            ? trimmed.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            : trimmed.replacingOccurrences(of: ",", with: "")
        guard let value = Double(normalized), value.isFinite else { return .invalid }
        return value == 0 ? .blank : .value(value)
    }

    /// The text a stored amount is edited as. Empty when there is nothing stored.
    static func text(_ value: Double?, decimalSeparator: String = Locale.autoupdatingCurrent.decimalSeparator ?? ".") -> String {
        guard let value, value != 0 else { return "" }
        if value == value.rounded() {
            return String(Int(value))
        }
        return String((value * 10).rounded() / 10).replacingOccurrences(of: ".", with: decimalSeparator)
    }

    static func whole(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }

    static func kilocalories(_ value: Double) -> String {
        "\(whole(value)) kcal"
    }
}

/// What the meal form holds while it is open. Amounts stay as typed until saving.
public struct MealDraft: Identifiable, Equatable, Sendable {
    /// The record's id: the existing one when editing, a new one when adding. Saving the same
    /// draft twice therefore lands on one record.
    public let id: UUID
    /// The record being changed. `nil` when adding.
    public let original: NutritionEntry?
    public var name: String
    public var meal: MealKind
    public var energyText: String
    public var proteinText: String
    public var carbsText: String
    public var fatText: String
    public var waterText: String
    public var consumedAt: Date
    public var copiedFromID: UUID?

    public var isNew: Bool {
        original == nil
    }

    public init(
        meal: MealKind,
        consumedAt: Date,
        name: String = "",
        energyText: String = "",
        proteinText: String = "",
        carbsText: String = "",
        fatText: String = "",
        waterText: String = ""
    ) {
        id = UUID()
        original = nil
        self.name = name
        self.meal = meal
        self.energyText = energyText
        self.proteinText = proteinText
        self.carbsText = carbsText
        self.fatText = fatText
        self.waterText = waterText
        self.consumedAt = consumedAt
    }

    public init(editing entry: NutritionEntry) {
        id = entry.id
        original = entry
        name = entry.name
        meal = entry.meal
        energyText = AmountText.text(entry.energyKilocalories)
        proteinText = AmountText.text(entry.proteinGrams)
        carbsText = AmountText.text(entry.carbohydrateGrams)
        fatText = AmountText.text(entry.fatGrams)
        copiedFromID = entry.copiedFromID
        waterText = AmountText.text(entry.waterMilliliters)
        consumedAt = entry.consumedAt
    }
}

/// The daily targets as typed. A blank field clears that target.
public struct NutritionTargetDraft: Equatable, Sendable {
    public var energyText: String
    public var proteinText: String
    public var waterText: String

    public init(energyText: String = "", proteinText: String = "", waterText: String = "") {
        self.energyText = energyText
        self.proteinText = proteinText
        self.waterText = waterText
    }
}

/// Optional, private nutrition for one day at a time: what was logged, the target the person set,
/// and what is left of it. Nothing here moves the target, and a day without records is shown as a
/// day without records, never as nothing eaten.
@MainActor
@Observable
public final class NutritionViewModel {
    /// Where the day's energy stands against the target.
    public enum EnergyStatus: Equatable, Sendable {
        /// No energy target. `consumed` is `nil` when nothing with energy is logged.
        case noTarget(consumed: Double?)
        /// A target, and nothing with energy logged. There is no "remaining" to report.
        case nothingLogged(target: Double)
        case remaining(Double, consumed: Double, target: Double)
        case over(by: Double, consumed: Double, target: Double)
    }

    /// Whether dietary records can be read from Apple Health.
    public enum HealthAccess: Equatable, Sendable {
        /// Health can't supply dietary data here.
        case unavailable(reason: String)
        /// Nothing has been asked. Asking takes an explicit tap.
        case notConnected
        /// Asked. Health does not reveal whether reading was allowed.
        case connected
        /// The person, or a restriction on the device, said no.
        case declined(reason: String)
    }

    /// Protein or water for the day, ready to show.
    public struct MeasureStat: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let symbolName: String
        /// "62 g", or "Nothing logged" when no record supplies it.
        public let value: String
        public let detail: String?
        /// Logged over target. `nil` unless both exist.
        public let progress: Double?
    }

    public static let privacyNote = "Stays on this device. Never shared with circles, challenges or sponsors."
    public static let healthExplanation = "Connecting asks Apple Health for read-only access to only what your targets use "
        + "(a water target asks for water, nothing else). It is a new permission, separate from activity, and InIt never writes anything to Health."
    public static let healthEverythingExplanation = "Or import everything: this asks for all five dietary records "
        + "(energy, protein, carbohydrate, fat and water), read-only."
    /// Whether the "import everything" action still has something to ask for.
    public var canConnectEverything: Bool {
        switch healthAccess {
        case .notConnected: true
        case .connected: connectedMeasures != Set(NutritionMeasure.allCases)
        default: false
        }
    }

    public static let healthUnavailableReason = "Apple Health nutrition isn't available in this build or on this device. "
        + "Meals you log here work the same without it."

    public private(set) var state: LoadState<NutritionDay> = .idle
    /// The start of the day being shown.
    public private(set) var selectedDay: Date
    /// Something went wrong outside a form (deleting, importing).
    public private(set) var errorMessage: String?
    /// Why the open form could not be saved.
    public private(set) var formError: String?
    public private(set) var healthAccess: HealthAccess
    /// The result of the last import, in words.
    public private(set) var healthMessage: String?
    public private(set) var isSaving = false
    public private(set) var isHealthBusy = false
    /// What Health access covers: everything after "import everything", otherwise just what the targets need.
    public private(set) var connectedMeasures: Set<NutritionMeasure> = []
    /// The measures the saved targets read, and so what a narrow connection asks for. Empty with no targets.
    public private(set) var targetMeasures: Set<NutritionMeasure> = []

    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        selectedDay = dependencies.engine.calendar.startOfDay(for: dependencies.dateProvider.now())
        healthAccess = dependencies.nutritionHealth == nil ? .unavailable(reason: Self.healthUnavailableReason) : .notConnected
    }

    private var user: UserID {
        dependencies.currentUserID
    }

    private var calendar: Calendar {
        dependencies.engine.calendar
    }

    private var now: Date {
        dependencies.dateProvider.now()
    }

    // MARK: The day

    public var day: NutritionDay? {
        state.value
    }

    public var isShowingToday: Bool {
        calendar.isDate(selectedDay, inSameDayAs: now)
    }

    /// The day switcher never goes past today.
    public var canShowNextDay: Bool {
        selectedDay < calendar.startOfDay(for: now)
    }

    public var dayTitle: String {
        isShowingToday ? "Today" : LogLine.when(selectedDay, calendar: calendar, now: now)
    }

    public var daySubtitle: String {
        var style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)
        style.timeZone = calendar.timeZone
        return selectedDay.formatted(style)
    }

    /// The latest moment a meal can be logged at: a meal can't be recorded ahead of time.
    public var latestMealTime: Date {
        now
    }

    public func load() async {
        if state.value == nil {
            state = .loading
        }
        let shown = selectedDay
        let interval = NutritionLedger.day(containing: shown, entries: [], target: nil, calendar: calendar).day
        let entries = await dependencies.nutrition.entries(for: user, in: interval)
        let target = await dependencies.nutrition.target(for: user)
        var authorization = await dependencies.nutritionHealth?.authorization()
        var scope: Set<NutritionMeasure> = authorization.map(Self.access(from:)) == .connected ? Set(NutritionMeasure.allCases) : []
        if let reader = dependencies.nutritionHealth, !Self.measures(for: target).isEmpty,
           authorization.map(Self.access(from:)) != .connected {
            // Not everything was allowed, but the measures the targets need may have been.
            let narrower = Self.measures(for: target)
            let status = await reader.authorization(for: narrower)
            if Self.access(from: status) == .connected {
                authorization = status
                scope = narrower
            }
        }
        // The day may have been switched while this was reading; the later load owns the screen.
        guard shown == selectedDay else { return }
        if let authorization {
            healthAccess = Self.access(from: authorization)
            connectedMeasures = scope
        }
        targetMeasures = Self.measures(for: target)
        state = .loaded(NutritionLedger.day(containing: shown, entries: entries, target: target, calendar: calendar))
    }

    /// The Health measures a target reads: calories, protein and water. A water target needs `dietaryWater` and nothing else.
    static func measures(for target: NutritionTarget?) -> Set<NutritionMeasure> {
        guard let target else { return [] }
        var result: Set<NutritionMeasure> = []
        if target.energyKilocalories != nil {
            result.insert(.energy)
        }
        if target.proteinGrams != nil {
            result.insert(.protein)
        }
        if target.carbohydrateGrams != nil {
            result.insert(.carbohydrate)
        }
        if target.fatGrams != nil {
            result.insert(.fat)
        }
        if target.waterMilliliters != nil {
            result.insert(.water)
        }
        return result
    }

    public func showPreviousDay() async {
        await show(dayOffset: -1)
    }

    public func showNextDay() async {
        guard canShowNextDay else { return }
        await show(dayOffset: 1)
    }

    public func showToday() async {
        await show(calendar.startOfDay(for: now))
    }

    private func show(dayOffset: Int) async {
        guard let moved = calendar.date(byAdding: .day, value: dayOffset, to: selectedDay) else { return }
        await show(calendar.startOfDay(for: moved))
    }

    private func show(_ day: Date) async {
        selectedDay = min(day, calendar.startOfDay(for: now))
        errorMessage = nil
        healthMessage = nil
        await load()
    }

    // MARK: Energy

    public var energyStatus: EnergyStatus? {
        guard let day else { return nil }
        guard let target = day.target?.energyKilocalories else { return .noTarget(consumed: day.energyConsumed) }
        guard let remaining = day.energyRemaining, let consumed = day.energyConsumed else { return .nothingLogged(target: target) }
        return remaining >= 0
            ? .remaining(remaining, consumed: consumed, target: target)
            : .over(by: -remaining, consumed: consumed, target: target)
    }

    /// The headline: what is left, how far over, or that nothing is logged. Never a made-up zero.
    public var energyHeadline: String {
        switch energyStatus {
        case nil: ""
        case .noTarget(consumed: nil), .nothingLogged: nothingLoggedText
        case let .noTarget(consumed: consumed?): "\(AmountText.kilocalories(consumed)) logged"
        case let .remaining(remaining, _, _): "\(AmountText.kilocalories(remaining)) left"
        case let .over(by, _, _): "Over by \(AmountText.kilocalories(by))"
        }
    }

    public var energyDetail: String {
        switch energyStatus {
        case nil: ""
        case .noTarget(consumed: nil): "No daily target set. A target is optional, and so is logging."
        case .noTarget: "Set a daily target to see what's left."
        case let .nothingLogged(target):
            "Target \(AmountText.kilocalories(target)). \(isShowingToday ? "Log a meal to see what's left." : "Nothing to subtract for this day.")"
        case let .remaining(_, consumed, target), let .over(_, consumed, target):
            "\(AmountText.whole(consumed)) of \(AmountText.kilocalories(target)) logged"
        }
    }

    /// Logged energy over the target. `nil` unless both exist, so an empty day draws no bar at all.
    public var energyProgress: Double? {
        switch energyStatus {
        case let .remaining(_, consumed, target), let .over(_, consumed, target): target > 0 ? min(1, consumed / target) : nil
        case nil, .noTarget, .nothingLogged: nil
        }
    }

    public var hasEnergyTarget: Bool {
        day?.target?.energyKilocalories != nil
    }

    private var nothingLoggedText: String {
        // Water or protein alone is a record, just not one with energy in it.
        guard day?.entries.isEmpty ?? true else { return "No calories logged\(isShowingToday ? " yet" : "")" }
        return isShowingToday ? "Nothing logged yet" : "Nothing logged"
    }

    public var stats: [MeasureStat] {
        guard let day else { return [] }
        return [
            stat(id: "protein", title: "Protein", symbolName: "bolt", logged: day.protein, target: day.target?.proteinGrams, unit: "g"),
            stat(id: "carbs", title: "Carbohydrates", symbolName: "leaf", logged: day.carbohydrates, target: nil, unit: "g"),
            stat(id: "fat", title: "Fat", symbolName: "circle.lefthalf.filled", logged: day.fat, target: nil, unit: "g"),
            stat(id: "water", title: "Water", symbolName: "drop", logged: day.water, target: day.target?.waterMilliliters, unit: "ml"),
        ]
    }

    private func stat(id: String, title: String, symbolName: String, logged: Double?, target: Double?, unit: String) -> MeasureStat {
        let targetText = target.map { "\(AmountText.whole($0)) \(unit)" }
        guard let logged else {
            return MeasureStat(
                id: id, title: title, symbolName: symbolName, value: "Nothing logged", detail: targetText.map { "Target \($0)" },
                progress: nil
            )
        }
        return MeasureStat(
            id: id, title: title, symbolName: symbolName, value: "\(AmountText.whole(logged)) \(unit)",
            detail: targetText.map { "of \($0)" },
            progress: target.flatMap { $0 > 0 ? min(1, logged / $0) : nil }
        )
    }

    // MARK: Meals

    /// A blank form. The time is now, or the same time of day on a past day that is being reviewed.
    public func newDraft() -> MealDraft {
        formError = nil
        let moment = defaultMoment()
        return MealDraft(meal: MealKind.suggested(at: moment, calendar: calendar), consumedAt: moment)
    }

    public func savedMeals() async -> [SavedMeal] {
        await dependencies.nutrition.savedMeals(for: user)
    }

    public func saveAsFavorite(_ entry: NutritionEntry) async {
        guard entry.ownerID == user, entry.provenance.isManual else { return }
        let saved = await savedMeals()
        let candidate = SavedMeal(from: entry, now: now)
        guard !saved.contains(where: { $0.name == candidate.name && $0.meal == candidate.meal
                && $0.energyKilocalories == candidate.energyKilocalories && $0.proteinGrams == candidate.proteinGrams
                && $0.carbohydrateGrams == candidate.carbohydrateGrams && $0.fatGrams == candidate.fatGrams
                && $0.waterMilliliters == candidate.waterMilliliters
        }) else { return }
        await dependencies.nutrition.save(candidate)
    }

    public func draft(for meal: SavedMeal) -> MealDraft {
        var draft = MealDraft(
            meal: meal.meal, consumedAt: defaultMoment(), name: meal.name,
            energyText: AmountText.text(meal.energyKilocalories), proteinText: AmountText.text(meal.proteinGrams),
            carbsText: AmountText.text(meal.carbohydrateGrams), fatText: AmountText.text(meal.fatGrams),
            waterText: AmountText.text(meal.waterMilliliters)
        )
        draft.copiedFromID = meal.id
        formError = nil
        return draft
    }

    /// The form for an existing record. `nil` for records from Apple Health: those are changed in the Health app.
    public func draft(for entry: NutritionEntry) -> MealDraft? {
        guard entry.provenance.isManual else { return nil }
        formError = nil
        return MealDraft(editing: entry)
    }

    public func clearFormError() {
        formError = nil
    }

    /// Adds the record, or replaces the one being edited. A time ahead of now is brought back to now.
    @discardableResult
    public func save(_ draft: MealDraft) async -> NutritionEntry? {
        formError = nil
        let moment = now
        guard let amounts = amounts(draft.energyText, draft.proteinText, draft.waterText) else { return nil }
        let carbs = AmountText.parse(draft.carbsText)
        let fat = AmountText.parse(draft.fatText)
        guard carbs != .invalid, fat != .invalid else {
            formError = "Use numbers only for carbohydrates and fat."
            return nil
        }
        let carbGrams: Double? = if case let .value(value) = carbs {
            value
        } else {
            nil
        }
        let fatGrams: Double? = if case let .value(value) = fat {
            value
        } else {
            nil
        }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let consumedAt = min(draft.consumedAt, moment)
        let entry: NutritionEntry
        if var changed = draft.original {
            changed.name = name
            changed.meal = draft.meal
            changed.energyKilocalories = amounts.energy
            changed.proteinGrams = amounts.protein
            changed.carbohydrateGrams = carbGrams
            changed.fatGrams = fatGrams
            changed.waterMilliliters = amounts.water
            changed.consumedAt = consumedAt
            changed.updatedAt = moment
            entry = changed
        } else {
            entry = NutritionEntry(
                id: draft.id, ownerID: user, name: name, meal: draft.meal, energyKilocalories: amounts.energy,
                proteinGrams: amounts.protein, carbohydrateGrams: carbGrams, fatGrams: fatGrams,
                waterMilliliters: amounts.water, consumedAt: consumedAt, createdAt: moment, copiedFromID: draft.copiedFromID
            )
        }
        isSaving = true
        defer { isSaving = false }
        do {
            try await dependencies.nutrition.save(entry)
        } catch {
            formError = Self.message(for: error)
            return nil
        }
        // Follow the record to the day it landed on, so one moved to another day isn't simply gone.
        selectedDay = calendar.startOfDay(for: consumedAt)
        errorMessage = nil
        healthMessage = nil
        await load()
        return entry
    }

    @discardableResult
    public func delete(_ entry: NutritionEntry) async -> Bool {
        guard entry.provenance.isManual else {
            errorMessage = NutritionError.notEditable.errorDescription
            return false
        }
        do {
            try await dependencies.nutrition.delete(id: entry.id, owner: user)
        } catch {
            errorMessage = Self.message(for: error)
            await load()
            return false
        }
        errorMessage = nil
        await load()
        return true
    }

    private func defaultMoment() -> Date {
        let moment = now
        guard !isShowingToday else { return moment }
        let time = calendar.dateComponents([.hour, .minute], from: moment)
        return calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: 0, of: selectedDay) ?? selectedDay
    }

    private func amounts(_ energy: String, _ protein: String, _ water: String) -> (energy: Double?, protein: Double?, water: Double?)? {
        var values: [Double?] = []
        for text in [energy, protein, water] {
            switch AmountText.parse(text) {
            case .blank: values.append(nil)
            case let .value(value): values.append(value)
            case .invalid:
                formError = "Use numbers only for calories, protein and water."
                return nil
            }
        }
        return (values[0], values[1], values[2])
    }

    // MARK: Targets

    public func targetDraft() -> NutritionTargetDraft {
        formError = nil
        let target = day?.target
        return NutritionTargetDraft(
            energyText: AmountText.text(target?.energyKilocalories),
            proteinText: AmountText.text(target?.proteinGrams),
            waterText: AmountText.text(target?.waterMilliliters)
        )
    }

    /// Stores the targets as typed. Blank fields clear that target; all blank clears the target altogether.
    @discardableResult
    public func saveTarget(_ draft: NutritionTargetDraft) async -> Bool {
        formError = nil
        guard let amounts = amounts(draft.energyText, draft.proteinText, draft.waterText) else { return false }
        let target = NutritionTarget(energyKilocalories: amounts.energy, proteinGrams: amounts.protein, waterMilliliters: amounts.water)
        if !target.isEmpty {
            // A target is held to the same limits as a record, so the ledger checks it as one.
            let probe = NutritionEntry(
                ownerID: user, name: "", meal: .snack, energyKilocalories: amounts.energy, proteinGrams: amounts.protein,
                waterMilliliters: amounts.water, consumedAt: now, createdAt: now
            )
            do {
                try NutritionLedger.validate(probe)
            } catch {
                formError = Self.message(for: error)
                return false
            }
        }
        await dependencies.nutrition.setTarget(target.isEmpty ? nil : target, for: user)
        await load()
        return true
    }

    // MARK: Apple Health

    /// Asks Apple Health for read access to just the measures the person's targets use (a water target asks for
    /// water only). With no target there is nothing narrow to ask for, so this falls back to `connectHealthEverything`.
    /// Only ever called from the person's own tap.
    public func connectHealth() async {
        guard !targetMeasures.isEmpty else { return await connectHealthEverything() }
        await connect(measures: targetMeasures)
    }

    /// The explicit "import everything" action: all five dietary types, after the screen has said what they are.
    public func connectHealthEverything() async {
        await connect(measures: Set(NutritionMeasure.allCases))
    }

    private func connect(measures: Set<NutritionMeasure>) async {
        guard let reader = dependencies.nutritionHealth, !isHealthBusy,
              healthAccess == .notConnected || (healthAccess == .connected && !measures.isSubset(of: connectedMeasures)) else { return }
        isHealthBusy = true
        defer { isHealthBusy = false }
        let everything = measures == Set(NutritionMeasure.allCases)
        let result = await Self.access(from: everything ? reader.requestAuthorization() : reader.requestAuthorization(for: measures))
        healthAccess = result
        connectedMeasures = result == .connected ? connectedMeasures.union(measures) : measures
    }

    /// Reads the shown day from Apple Health and keeps whatever isn't already here.
    public func importFromHealth() async {
        guard let reader = dependencies.nutritionHealth, healthAccess == .connected, let day, !isHealthBusy else { return }
        isHealthBusy = true
        defer { isHealthBusy = false }
        errorMessage = nil
        healthMessage = nil
        do {
            let records = try await reader.records(for: user, measures: connectedMeasures, in: day.day, now: now)
                .filter { $0.consumedAt >= day.day.start && $0.consumedAt < day.day.end }
            let added = await dependencies.nutrition.importHealthRecords(records, for: user)
            healthMessage = Self.importSummary(added)
            await load()
        } catch {
            errorMessage = "Couldn't read from Apple Health just now. Nothing was changed."
        }
    }

    static func importSummary(_ added: Int) -> String {
        switch added {
        case 0: "Nothing new to import"
        case 1: "1 new record imported from Apple Health"
        default: "\(added) new records imported from Apple Health"
        }
    }

    static func access(from authorization: TrackingAuthorization) -> HealthAccess {
        switch authorization {
        case .notDetermined: .notConnected
        case .authorized, .requested: .connected
        case .denied:
            .declined(
                reason: "Nutrition access is off. To change it, open Health, tap your profile picture, then Apps under Privacy, and select InIt."
            )
        case .restricted: .declined(reason: "Health access is restricted on this device.")
        case let .unavailable(reason): .unavailable(reason: reason)
        }
    }

    private static func message(for error: any Error) -> String {
        (error as? any LocalizedError)?.errorDescription ?? "That couldn't be saved. Nothing was changed."
    }
}
