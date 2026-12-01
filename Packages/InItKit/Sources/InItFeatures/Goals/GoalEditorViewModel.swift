import Foundation
import InItCore
import Observation

/// Create or edit a goal. Pure state + validation; the view is thin.
@MainActor
@Observable
public final class GoalEditorViewModel {
    public enum MetricKind: String, CaseIterable, Sendable, Identifiable {
        case count
        case duration
        case quantity
        case completion
        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .count: "Times"
            case .duration: "Minutes"
            case .quantity: "Amount"
            case .completion: "Check off"
            }
        }

        public var hint: String {
            switch self {
            case .count: "e.g. 3 workouts"
            case .duration: "e.g. 20 minutes"
            case .quantity: "e.g. 500 dollars, 8,000 steps"
            case .completion: "A simple yes for the period"
            }
        }
    }

    public enum CadenceKind: String, CaseIterable, Sendable, Identifiable {
        case daily
        case weekly
        case total
        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .daily: "Every day"
            case .weekly: "Every week"
            case .total: "One big target"
            }
        }
    }

    public var title = "" {
        didSet { suggestCategory() }
    }

    public var detail = ""
    /// The area the goal belongs to. Until the person picks one, it follows what the name suggests.
    public var category: GoalCategory = .other {
        didSet {
            if !suppressCategoryTracking {
                userChoseCategory = true
            }
            if !userChoseVisibility {
                visibility = GoalVisibility.default(for: category)
            }
        }
    }

    /// A new goal starts as a simple check-off, so a name is all it needs.
    public var metricKind: MetricKind = .completion
    public var unitLabel = ""
    public var targetText = ""
    public var cadence: CadenceKind = .weekly
    public var deadline: Date?
    public var visibility: GoalVisibility = .private {
        didSet {
            if !suppressVisibilityTracking {
                userChoseVisibility = true
            }
        }
    }

    public var tracking: TrackingPreference = .manual {
        didSet { reconcileTrackingSource() }
    }

    /// The automatic source chosen for this goal. Only meaningful while `tracking` is automatic.
    public var trackingSource: TrackingSourceID?
    /// Optional answer to "where do you usually work out?". Never required.
    public var workoutPlace: WorkoutPlacePreference?
    public private(set) var validationMessage: String?
    public private(set) var isSaving = false
    public let isEditing: Bool
    private var userChoseVisibility = false
    private var suppressVisibilityTracking = false
    private var userChoseCategory = false
    private var suppressCategoryTracking = false
    /// Where the area starts when the name gives no clue.
    private var baseCategory: GoalCategory = .other
    private let existing: Goal?
    private let ownerID: UserID
    private let newGoalID: GoalID
    private let repository: any GoalRepository
    private let trackingStore: any TrackingStore
    private let now: () -> Date

    public init(
        dependencies: AppDependencies,
        goal: Goal? = nil,
        category: GoalCategory? = nil,
        proposal: GoalProposal? = nil,
        newGoalID: GoalID = GoalID(),
        now: @escaping () -> Date = Date.init
    ) {
        ownerID = dependencies.currentUserID
        self.newGoalID = newGoalID
        repository = dependencies.goals
        trackingStore = dependencies.tracking.store
        existing = goal
        isEditing = goal != nil
        self.now = now
        suppressVisibilityTracking = true
        suppressCategoryTracking = true
        if let goal = goal ?? proposal?.makeGoal(ownerID: ownerID, now: now()) {
            // An existing goal, or a proposal, already says what it is.
            userChoseCategory = true
            title = goal.title
            detail = goal.detail ?? ""
            self.category = goal.category
            switch goal.target.metric {
            case let .count(unit): metricKind = .count
                unitLabel = unit
            case .duration: metricKind = .duration
            case let .quantity(unit): metricKind = .quantity
                unitLabel = unit
            case .completion: metricKind = .completion
            }
            targetText = Self.format(goal.target.metric == .duration ? goal.target.value / 60 : goal.target.value)
            switch goal.target.cadence {
            case .daily: cadence = .daily
            case .weekly: cadence = .weekly
            case let .total(deadline): cadence = .total
                self.deadline = deadline
            }
            visibility = goal.visibility
            tracking = goal.tracking
            trackingSource = goal.trackingSource
            userChoseVisibility = true
        } else if let category {
            baseCategory = category
            self.category = category
            visibility = GoalVisibility.default(for: category)
        } else {
            visibility = GoalVisibility.default(for: self.category)
        }
        suppressVisibilityTracking = false
        suppressCategoryTracking = false
    }

    /// Keeps the area in step with the name while the person hasn't chosen one themselves.
    private func suggestCategory() {
        guard !isEditing, !userChoseCategory, !suppressCategoryTracking else { return }
        let suggested = GoalCategory.suggested(forTitle: title) ?? baseCategory
        guard suggested != category else { return }
        suppressCategoryTracking = true
        category = suggested
        suppressCategoryTracking = false
    }

    /// Sources that fit what is being measured right now. Empty means manual check-ins only.
    public var suitableSources: [TrackingSource] {
        TrackingImporter.suitableSources(metric: currentMetric, category: category).compactMap(TrackingSource.source)
    }

    /// Asked only for goals where a place could matter, and only once automatic tracking is on.
    public var asksWorkoutPlace: Bool {
        tracking == .automaticWhenAuthorized && (category == .fitness || category == .sports)
    }

    private var currentMetric: GoalMetric {
        switch metricKind {
        case .count: .count(unitLabel: unitLabel.trimmingCharacters(in: .whitespaces))
        case .duration: .duration
        case .quantity: .quantity(unitLabel: unitLabel.trimmingCharacters(in: .whitespaces))
        case .completion: .completion
        }
    }

    /// Keeps the chosen source valid as the goal's shape changes.
    public func reconcileTrackingSource() {
        guard tracking == .automaticWhenAuthorized else { return }
        let ids = suitableSources.map(\.id)
        if let trackingSource, ids.contains(trackingSource) {
            return
        }
        trackingSource = ids.first
    }

    private var resolvedTrackingSource: TrackingSourceID? {
        guard tracking == .automaticWhenAuthorized, let trackingSource,
              suitableSources.contains(where: { $0.id == trackingSource }) else { return nil }
        return trackingSource
    }

    public func loadTrackingContext() async {
        workoutPlace = await trackingStore.gymSettings().preference
    }

    public var isSensitive: Bool {
        category.isSensitiveByDefault
    }

    public var needsUnit: Bool {
        metricKind == .count || metricKind == .quantity
    }

    public var targetValue: Double? {
        if metricKind == .completion {
            return 1
        }
        let cleaned = targetText.replacingOccurrences(of: ",", with: "")
        guard let value = Double(cleaned), value > 0 else { return nil }
        return metricKind == .duration ? value * 60 : value
    }

    public func validate() -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            validationMessage = "Give your goal a name."
            return false
        }
        if trimmed.count > 60 {
            validationMessage = "Keep the name under 60 characters."
            return false
        }
        if targetValue == nil {
            validationMessage = metricKind == .duration ? "How many minutes per period?" : "Set a target greater than zero."
            return false
        }
        if needsUnit, unitLabel.trimmingCharacters(in: .whitespaces).isEmpty {
            validationMessage = "What are you counting? (runs, pages, dollars…)"
            return false
        }
        if cadence == .total, let deadline, deadline < now() {
            validationMessage = "Pick a deadline in the future."
            return false
        }
        validationMessage = nil
        return true
    }

    public func buildGoal() -> Goal? {
        guard validate(), let value = targetValue else { return nil }
        let metric: GoalMetric = switch metricKind {
        case .count: .count(unitLabel: unitLabel.trimmingCharacters(in: .whitespaces))
        case .duration: .duration
        case .quantity: .quantity(unitLabel: unitLabel.trimmingCharacters(in: .whitespaces))
        case .completion: .completion
        }
        let goalCadence: GoalCadence = switch cadence {
        case .daily: .daily
        case .weekly: .weekly
        case .total: .total(deadline: deadline)
        }
        let target = GoalTarget(metric: metric, value: value, cadence: goalCadence)
        if var goal = existing {
            goal.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            goal.detail = detail.isEmpty ? nil : detail
            goal.category = category
            goal.target = target
            goal.visibility = visibility
            goal.tracking = tracking
            if goal.trackingSource != resolvedTrackingSource {
                // A different source starts from now: what the old one already counted stays counted once.
                goal.trackingSince = resolvedTrackingSource == nil ? nil : now()
            }
            goal.trackingSource = resolvedTrackingSource
            return goal
        }
        return Goal(
            id: newGoalID,
            ownerID: ownerID,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            detail: detail.isEmpty ? nil : detail,
            category: category,
            target: target,
            visibility: visibility,
            tracking: tracking,
            trackingSource: resolvedTrackingSource,
            createdAt: now()
        )
    }

    /// Saves and returns the goal, or nil when validation failed.
    public func save() async -> Goal? {
        guard let goal = buildGoal() else { return nil }
        isSaving = true
        defer { isSaving = false }
        do {
            try await repository.save(goal)
            if asksWorkoutPlace, let workoutPlace {
                var settings = await trackingStore.gymSettings()
                settings.preference = workoutPlace
                await trackingStore.saveGymSettings(settings)
            }
            return goal
        } catch {
            validationMessage = "Couldn't save the goal. Please try again."
            return nil
        }
    }

    static func format(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(value)) : String(value)
    }
}
