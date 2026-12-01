import Foundation
import InItCore
import Observation

/// A check-in opened for correction. The amount is edited in the unit the person thinks in:
/// minutes for a duration, the goal's own unit otherwise.
public struct LogEntryDraft: Identifiable, Equatable, Sendable {
    public let item: ActivityLogItem
    /// The record as it is stored now. Saving re-records it under the same id.
    public let entry: ProgressEntry
    /// "minutes", "pages". `nil` for a done/not-done check-in, which has no amount to change.
    public let unitLabel: String?
    public var valueText: String
    public var recordedAt: Date
    /// What one typed unit is worth in the stored value (60 for minutes kept as seconds).
    let scale: Double

    public var id: ProgressEntryID {
        entry.id
    }

    public var title: String {
        item.title
    }
}

/// The personal activity log: every record the stores hold, newest first, grouped by day, with
/// filters and corrections. Nothing is listed that a store didn't supply.
@MainActor
@Observable
public final class ActivityLogViewModel {
    public enum DateRange: String, CaseIterable, Identifiable, Sendable {
        case all
        case today
        case week
        case month

        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .all: "All time"
            case .today: "Today"
            case .week: "This week"
            case .month: "This month"
            }
        }
    }

    /// One calendar day of the log.
    public struct DaySection: Identifiable, Equatable, Sendable {
        /// The start of the day.
        public let day: Date
        public let title: String
        public let items: [ActivityLogItem]

        public var id: Date {
            day
        }
    }

    public private(set) var state: LoadState<[ActivityLogItem]> = .idle
    public private(set) var selectedKinds: Set<ActivityLogItem.Kind> = []
    public private(set) var selectedCategories: Set<GoalCategory> = []
    public var range: DateRange = .all
    /// Something went wrong outside the correction form.
    public private(set) var errorMessage: String?
    /// Why the open correction could not be saved.
    public private(set) var formError: String?
    public private(set) var isSaving = false

    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var calendar: Calendar {
        dependencies.engine.calendar
    }

    private var now: Date {
        dependencies.dateProvider.now()
    }

    // MARK: The log

    /// Everything, newest first, before any filter.
    public var items: [ActivityLogItem] {
        state.value ?? []
    }

    public func load() async {
        if state.value == nil {
            state = .loading
        }
        let loaded = await ActivityLogService(dependencies: dependencies).load()
        state = .loaded(loaded)
        // A filter whose chip is gone could not be switched off again.
        selectedKinds.formIntersection(loaded.map(\.kind))
        selectedCategories.formIntersection(loaded.compactMap(\.category))
    }

    // MARK: Filters

    /// The kinds that occur in the log, in their standard order.
    public var availableKinds: [ActivityLogItem.Kind] {
        let present = Set(items.map(\.kind))
        return ActivityLogItem.Kind.allCases.filter(present.contains)
    }

    /// The goal categories that occur in the log, in their standard order.
    public var availableCategories: [GoalCategory] {
        let present = Set(items.compactMap(\.category))
        return GoalCategory.allCases.filter(present.contains)
    }

    public var hasActiveFilters: Bool {
        !selectedKinds.isEmpty || !selectedCategories.isEmpty || range != .all
    }

    public func toggle(_ kind: ActivityLogItem.Kind) {
        if selectedKinds.remove(kind) == nil {
            selectedKinds.insert(kind)
        }
    }

    public func toggle(_ category: GoalCategory) {
        if selectedCategories.remove(category) == nil {
            selectedCategories.insert(category)
        }
    }

    public func clearFilters() {
        selectedKinds = []
        selectedCategories = []
        range = .all
    }

    public var filteredItems: [ActivityLogItem] {
        ActivityLogBuilder.filtered(items, kinds: selectedKinds, categories: selectedCategories, in: interval(for: range))
    }

    /// The filtered log, one section per calendar day, newest day first.
    public var sections: [DaySection] {
        let moment = now
        let byDay = Dictionary(grouping: filteredItems) { calendar.startOfDay(for: $0.timestamp) }
        return byDay.keys.sorted(by: >).map { day in
            DaySection(day: day, title: title(for: day, now: moment), items: byDay[day] ?? [])
        }
    }

    /// "Today", "Yesterday", then the day and month, with the year once the log reaches back into another one.
    private func title(for day: Date, now moment: Date) -> String {
        if calendar.isDate(day, inSameDayAs: moment) {
            return "Today"
        }
        let when = LogLine.when(day, calendar: calendar, now: moment)
        let daysAgo = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: moment)).day ?? 0
        if daysAgo <= 1 || calendar.isDate(day, equalTo: moment, toGranularity: .year) {
            return when
        }
        return "\(when) \(calendar.component(.year, from: day))"
    }

    /// The latest moment a record can be moved to: nothing is logged ahead of time.
    public var latestEntryTime: Date {
        now
    }

    func interval(for range: DateRange) -> DateInterval? {
        switch range {
        case .all: nil
        case .today: calendar.dateInterval(of: .day, for: now)
        case .week: calendar.dateInterval(of: .weekOfYear, for: now)
        case .month: calendar.dateInterval(of: .month, for: now)
        }
    }

    // MARK: Corrections

    /// Whether the record behind a line can be removed here. Check-ins need a store that can delete.
    public func canDelete(_ item: ActivityLogItem) -> Bool {
        guard item.canCorrect else { return false }
        switch item.reference {
        case .entry: return dependencies.goalMaintenance != nil
        case .meal: return true
        case .achievement, .goal: return false
        }
    }

    /// Why a line can't be changed here, in plain words. `nil` when it can.
    public static func readOnlyReason(for item: ActivityLogItem) -> String? {
        guard !item.canCorrect else { return nil }
        switch item.kind {
        case .goalCompletion: return "Worked out from your check-ins. Correct a check-in and this follows."
        case .milestone: return "Milestones are earned from your activity, so there is nothing to edit."
        case .focusSession: return "Recorded by the focus timer, so it can't be changed here."
        case .manualCheckIn, .customEntry, .healthSync, .workout, .meal:
            if item.provenance.localizedCaseInsensitiveContains("Apple Health") {
                return "From Apple Health: change it in the Health app."
            }
            return "Recorded automatically, so it can't be changed here."
        }
    }

    /// Opens a check-in for correction. `nil` for anything that isn't a manual check-in, or one that has since gone.
    public func entryDraft(for item: ActivityLogItem) async -> LogEntryDraft? {
        guard item.canCorrect, case let .entry(entryID, goalID) = item.reference else { return nil }
        let stored = await (try? dependencies.goals.entries(for: goalID)) ?? []
        guard let entry = stored.first(where: { $0.id == entryID }), entry.source == .manual else {
            errorMessage = "That record is no longer there."
            await load()
            return nil
        }
        formError = nil
        errorMessage = nil
        let unit: (label: String?, scale: Double) = switch item.measure {
        case let .count(_, unit): (unit, 1)
        case .seconds: ("minutes", 60)
        case .kilocalories: ("kcal", 1)
        case .none: (nil, 1)
        }
        return LogEntryDraft(
            item: item,
            entry: entry,
            unitLabel: unit.label,
            valueText: unit.label == nil ? "" : AmountText.text(entry.value / unit.scale),
            recordedAt: entry.recordedAt,
            scale: unit.scale
        )
    }

    /// The meal behind a line, ready for the meal form. `nil` unless it was typed in here and still exists.
    public func mealDraft(for item: ActivityLogItem) async -> MealDraft? {
        guard item.canCorrect, case let .meal(id) = item.reference else { return nil }
        let stored = await dependencies.nutrition.entries(
            for: dependencies.currentUserID,
            in: DateInterval(start: item.timestamp, duration: 1)
        )
        guard let meal = stored.first(where: { $0.id == id }), meal.provenance.isManual else {
            errorMessage = NutritionError.notFound.errorDescription
            await load()
            return nil
        }
        errorMessage = nil
        return MealDraft(editing: meal)
    }

    /// Re-records the check-in under its own id, so the log keeps one line for it. A time ahead of now is brought back to now.
    @discardableResult
    public func save(_ draft: LogEntryDraft) async -> Bool {
        formError = nil
        var entry = draft.entry
        if draft.unitLabel != nil {
            guard case let .value(amount) = AmountText.parse(draft.valueText), amount > 0 else {
                formError = "Enter an amount greater than zero."
                return false
            }
            entry.value = amount * draft.scale
        }
        entry.recordedAt = min(draft.recordedAt, now)
        isSaving = true
        defer { isSaving = false }
        do {
            try await dependencies.goals.record(entry)
        } catch {
            formError = "Couldn't save the change. Nothing was altered."
            return false
        }
        await load()
        return true
    }

    /// Removes the record behind a line, where that is possible here.
    @discardableResult
    public func delete(_ item: ActivityLogItem) async -> Bool {
        guard canDelete(item) else { return false }
        switch item.reference {
        case let .entry(id, _):
            guard let maintenance = dependencies.goalMaintenance else { return false }
            await maintenance.deleteEntry(id: id)
        case let .meal(id):
            do {
                try await dependencies.nutrition.delete(id: id, owner: dependencies.currentUserID)
            } catch {
                errorMessage = (error as? any LocalizedError)?.errorDescription ?? "Couldn't delete that. Nothing was changed."
                await load()
                return false
            }
        case .achievement, .goal:
            return false
        }
        errorMessage = nil
        await load()
        return true
    }
}
