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
        case monthly
        case total
        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .daily: "Every day"
            case .weekly: "Every week"
            case .monthly: "Every month"
            case .total: "One big target"
            }
        }
    }

    public var title = "" {
        didSet {
            suggestCategory()
            inferShape()
            recognizeObjective()
            // "Study 45 minutes" may already be a duration the person set: the words alone can suggest the timer.
            applyTrackingDefault()
        }
    }

    // MARK: Objectives and similar goals

    /// A broad outcome in the name ("Lose weight"). Milo then proposes a few commitments that work toward it.
    public private(set) var objective: GoalObjective?
    /// Milo's commitments for `objective`, each with an existing goal that already covers it, if any.
    public private(set) var recommendations: [ObjectiveRecommendation] = []
    /// The commitments the person picked. Starts empty: nothing is added without an explicit choice.
    public private(set) var chosenRecommendations: Set<String> = []
    /// The person said "not now" to Milo's suggestions for this goal.
    public private(set) var objectiveDismissed = false
    /// An active goal that looks like the one about to be created. Saving waits for the person's choice.
    public private(set) var similarGoal: Goal?
    /// The similar goal the person already said to keep alongside this one. Any other similar goal is still raised.
    private var acceptedSimilarID: GoalID?
    /// Whether Milo's commitments are offered at all. Off where the caller keeps its own list of goals (onboarding).
    private let offersObjectives: Bool
    private var activeGoals: [Goal] = []

    public var detail = ""
    public private(set) var healthKind: HealthGoalKind?
    var weightSetup = WeightSetupDraft()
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
    public var metricKind: MetricKind = .completion {
        didSet { noteShapeChoice() }
    }

    public var unitLabel = "" {
        didSet { noteShapeChoice() }
    }

    public var targetText = "" {
        didSet { noteShapeChoice() }
    }

    public var cadence: CadenceKind = .weekly {
        didSet { noteShapeChoice() }
    }

    /// A floor ("at least 8 hours") or a ceiling ("at most 2 hours"). Floors are the default.
    public var bound: TargetBound = .atLeast
    /// How a duration is typed: minutes or hours. Stored as seconds either way.
    public var durationUnit: TargetUnit = .minutes
    /// The person's explicit consent to count this commitment's progress in groups. Off until they turn it on.
    public var sharesProgress = false
    /// Whether friends and circle-mates may find this commitment through matching. Starts on for ordinary goals and off for
    /// anything sensitive, and is only a consent once the person saves.
    public var allowsMatching: Bool {
        get { matchingTouched ? matchingChoice : (MatchingConsent.suggestedDefault(for: category, title: title) == .allowed) }
        set {
            matchingChoice = newValue
            matchingTouched = true
        }
    }

    private var matchingChoice = true
    private var matchingTouched = false
    /// Sensitive goals are never offered for matching unless the person turns it on.
    public var matchingIsSensitive: Bool {
        MatchingConsent.suggestedDefault(for: category, title: title) == .unset
    }

    var matchingConsent: MatchingConsent {
        allowsMatching ? .allowed : .declined
    }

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

    // MARK: Apple Health and the person's gym

    /// Where Apple Health stands on this device. `nil` until `loadTrackingContext()` has asked.
    public private(set) var healthStatus: TrackingAuthorization?
    public private(set) var isConnectingHealth = false
    /// True when the Health answers come from a labelled stand-in (development previews, UI tests).
    public private(set) var isHealthSimulated = false
    /// Places saved for noticing gym visits. They belong to the device, not to this goal.
    public private(set) var gymLocations: [GymLocation] = []
    public private(set) var gymResults: [PlaceResult] = []
    public private(set) var gymSearchMessage: String?
    public private(set) var isSearchingGym = false
    /// Where location access stands. `nil` when this build has nothing that can notice a visit.
    public private(set) var locationStatus: TrackingAuthorization?
    public var gymQuery = ""

    // MARK: Schedule

    /// How a daily commitment picks its days.
    public enum DayPattern: String, CaseIterable, Sendable, Identifiable {
        case everyDay
        case chosenDays
        case everyFewDays
        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .everyDay: "Every day"
            case .chosenDays: "Certain days"
            case .everyFewDays: "Every few days"
            }
        }
    }

    public var dayPattern: DayPattern = .everyDay
    /// Weekdays the commitment is on, in `Calendar`'s numbering (1 is Sunday). The rest are rest days.
    public var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    public var dayInterval = 2
    /// When the commitment begins. `nil` means when the goal is created.
    public var startDate: Date?
    /// The last day it runs. `nil` means it is ongoing.
    public var endDate: Date?
    public private(set) var reminders: [ReminderTime] = []
    /// The time zone the goal's days are counted in.
    public private(set) var timeZoneIdentifier: String = TimeZone.autoupdatingCurrent.identifier
    /// Where reminders stand with the system. `nil` when this build can't deliver them.
    public private(set) var reminderAuthorization: ReminderAuthorization?

    private var userChoseVisibility = false
    private var suppressVisibilityTracking = false
    private var userChoseCategory = false
    private var suppressCategoryTracking = false
    /// The person set the amount, unit or cadence themselves: the name no longer shapes the target.
    private var userShapedTarget = false
    private var suppressShapeTracking = false
    /// The target currently on the form came from the name, so a name that stops naming one can take it back.
    private var shapeCameFromWords = false
    /// Where the area starts when the name gives no clue.
    private var baseCategory: GoalCategory = .other
    /// The person switched tracking themselves. Until they do, a new goal follows what is connected.
    private var userChoseTracking = false
    /// Tracking is on because Health was already connected, not because anyone tapped anything.
    private var followsTrackingDefault = false
    /// The person's answer to "count visits for this goal". `nil` follows the default.
    private var gymPickupChoice: Bool?
    private let existing: Goal?
    private let ownerID: UserID
    private let newGoalID: GoalID
    private let repository: any GoalRepository
    private let trackingStore: any TrackingStore
    private let dependencies: AppDependencies
    private let now: () -> Date

    public init(
        dependencies: AppDependencies,
        goal: Goal? = nil,
        category: GoalCategory? = nil,
        proposal: GoalProposal? = nil,
        newGoalID: GoalID = GoalID(),
        offersObjectives: Bool = true,
        now: @escaping () -> Date = Date.init
    ) {
        ownerID = dependencies.currentUserID
        self.newGoalID = newGoalID
        self.offersObjectives = offersObjectives
        repository = dependencies.goals
        trackingStore = dependencies.tracking.store
        self.dependencies = dependencies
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
            bound = goal.target.bound
            sharesProgress = goal.sharesProgress
            if goal.matchingConsent != .unset {
                matchingChoice = goal.matchingConsent == .allowed
                matchingTouched = true
            }
            if goal.target.metric == .duration {
                // Whole hours read better as hours; everything else stays in minutes.
                durationUnit = goal.target.value >= 3600 && goal.target.value.truncatingRemainder(dividingBy: 3600) == 0 ? .hours : .minutes
                targetText = Self.format(goal.target.value / durationUnit.baseFactor)
            } else {
                targetText = Self.format(goal.target.value)
            }
            switch goal.target.cadence {
            case .daily: cadence = .daily
            case .weekly: cadence = .weekly
            case .monthly: cadence = .monthly
            case let .total(deadline): cadence = .total
                self.deadline = deadline
            }
            visibility = goal.visibility
            tracking = goal.tracking
            trackingSource = goal.trackingSource
            userChoseVisibility = true
            if existing != nil {
                startDate = goal.startDate
            }
            if let schedule = goal.schedule {
                if schedule.hasRestDays {
                    dayPattern = .chosenDays
                    weekdays = schedule.weekdays
                } else if let interval = schedule.dayInterval {
                    dayPattern = .everyFewDays
                    dayInterval = interval
                }
                endDate = schedule.endDate
                reminders = schedule.reminders
                // A goal saved without a zone has always followed the device, and keeps doing so.
                timeZoneIdentifier = schedule.timeZoneIdentifier ?? timeZoneIdentifier
            }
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
    private func noteShapeChoice() {
        if !suppressShapeTracking {
            userShapedTarget = true
        }
    }

    /// "Walk 10,000 steps every day" sets 10,000 steps, daily, counted by Apple Health. Only for a new goal,
    /// and only until the person sets the target or the tracking themselves (`TypedGoalShape`).
    private func inferShape() {
        guard !isEditing, healthKind == nil, !userShapedTarget else { return }
        suppressShapeTracking = true
        defer { suppressShapeTracking = false }
        guard let shape = TypedGoalShape.infer(from: title) else {
            if shapeCameFromWords {
                metricKind = .completion
                unitLabel = ""
                targetText = ""
                cadence = .weekly
                shapeCameFromWords = false
                shapeChanged()
            }
            return
        }
        switch shape.metric {
        case .duration:
            metricKind = .duration
            unitLabel = ""
            let hours = shape.amount >= 60 && shape.amount.truncatingRemainder(dividingBy: 60) == 0
            durationUnit = hours ? .hours : .minutes
            targetText = Self.format(hours ? shape.amount / 60 : shape.amount)
        case let .quantity(unit):
            metricKind = .quantity
            unitLabel = unit
            targetText = Self.format(shape.amount)
        case let .count(unit):
            metricKind = .count
            unitLabel = unit
            targetText = Self.format(shape.amount)
        case .completion:
            metricKind = .completion
        }
        cadence = switch shape.cadence {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .total: .total
        }
        shapeCameFromWords = true
        // The existing rule decides tracking: on with Apple Health when it's connected and a reading fits,
        // otherwise the form offers the "Apple Health" switch for this reading.
        shapeChanged()
    }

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
        activeGoals = await loadActiveGoals()
        refreshRecommendations()
        let settings = await trackingStore.gymSettings()
        workoutPlace = settings.preference
        gymLocations = settings.locations
        if let existing {
            gymPickupChoice = settings.countsVisits(for: existing.id)
        }
        let coordinator = TrackingCoordinator(dependencies: dependencies)
        healthStatus = await currentHealthStatus(coordinator)
        isHealthSimulated = coordinator.isHealthAuthorizationFixture
        locationStatus = await dependencies.tracking.gymMonitor?.authorization()
        reminderAuthorization = await dependencies.reminders?.authorization()
        applyTrackingDefault()
    }

    // MARK: Apple Health

    /// Where access stands for the reading this goal would use, not for the whole of Health: each
    /// source is requested on its own, so one being connected says nothing about another.
    private func currentHealthStatus(_ coordinator: TrackingCoordinator) async -> TrackingAuthorization {
        if let source = healthSource, let status = await coordinator.status(for: source.id) {
            if !status.isEnabled {
                return .notDetermined
            }
            if case .unavailable = status.authorization {
                // No reader here: say so in the words Health itself uses.
                return await coordinator.healthAuthorizationStatus()
            }
            return status.authorization
        }
        return await coordinator.healthAuthorizationStatus()
    }

    @ObservationIgnored private var cardModel: AutomaticTrackingCardModel?

    /// The "Automatically tracked" card for the goal as it is being edited. Choices follow the goal's
    /// shape; what the card changes lands on this draft and is saved with the goal.
    public var trackingCardModel: AutomaticTrackingCardModel {
        if let cardModel {
            return cardModel
        }
        let model = AutomaticTrackingCardModel(
            dependencies: dependencies,
            suitable: AutomaticTrackingCardModel.choices(from: suitableSources, keeping: trackingSource),
            source: trackingSource,
            isTracking: tracking == .automaticWhenAuthorized && trackingSource != nil,
            onChange: { [weak self] isTracking, source in
                await self?.applyCardChange(isTracking: isTracking, source: source)
            }
        )
        cardModel = model
        return model
    }

    /// Brings the card's choices in line with the goal's current shape.
    public func syncTrackingCard() {
        cardModel?.suitable = AutomaticTrackingCardModel.choices(from: suitableSources, keeping: trackingSource)
    }

    private func applyCardChange(isTracking: Bool, source: TrackingSourceID?) async {
        userChoseTracking = true
        followsTrackingDefault = false
        if isTracking, let source {
            trackingSource = source
            tracking = .automaticWhenAuthorized
        } else {
            tracking = .manual
        }
        healthStatus = await currentHealthStatus(TrackingCoordinator(dependencies: dependencies))
    }

    /// The Apple Health reading that fits this goal as it stands, if one does.
    public var healthSource: TrackingSource? {
        suitableSources.first { $0.permission == .health }
    }

    /// This goal is set to be filled in from Apple Health.
    public var tracksWithHealth: Bool {
        guard tracking == .automaticWhenAuthorized, let trackingSource else { return false }
        return TrackingSource.source(trackingSource)?.permission == .health && suitableSources.contains { $0.id == trackingSource }
    }

    public var isHealthConnected: Bool {
        healthStatus?.mayHaveAccess ?? false
    }

    /// The system can still be asked. After an answer it never is again; Settings is where it changes.
    public var canConnectHealth: Bool {
        healthSource != nil && (healthStatus?.canAsk ?? false)
    }

    /// Said plainly on the goal while it is being set up, so nobody has to open "More options" to
    /// find out whether Apple Health is involved.
    public var healthHeadline: String {
        if tracksWithHealth {
            return isHealthConnected ? "Tracking with Apple Health" : "Apple Health isn't connected yet"
        }
        return "Track with Apple Health"
    }

    public var healthDetail: String {
        guard let source = healthSource else { return "" }
        if case let .unavailable(reason) = healthStatus {
            return "\(reason) Check-ins by hand count just the same."
        }
        let reading = source.title.lowercased()
        if tracksWithHealth, isHealthConnected {
            return "\(source.detail) You can still check in by hand."
        }
        if isHealthConnected {
            return "Apple Health is connected. Turn this on and \(reading) fill this goal in for you."
        }
        switch healthStatus {
        case .denied, .restricted:
            return "Health access is off for InIt in Settings. Check-ins by hand count just the same."
        default:
            return "Connect Apple Health and \(reading) fill this goal in for you. Read-only, and never used for ads."
        }
    }

    /// What the row on the short form says under the headline: the reading, and the gym if one counts.
    public var trackingRowDetail: String {
        guard let source = healthSource else { return "" }
        if case let .unavailable(reason) = healthStatus {
            return reason
        }
        var parts: [String] = []
        if tracksWithHealth, isHealthConnected {
            parts.append(source.title)
        } else if isHealthConnected {
            parts.append("Off for this goal")
        } else {
            parts.append("Connect to count \(source.title.lowercased()) for you")
        }
        if canCountGymVisits {
            if isCountingGymVisits, let gym = gymLocations.first {
                parts.append(gymLocations.count == 1 ? "visits to \(gym.name) count too" : "gym visits count too")
            } else if gymLocations.isEmpty {
                parts.append("add your gym")
            }
        }
        return parts.joined(separator: " · ")
    }

    /// The switch on the goal. Counts as the person's own choice from then on.
    public func setTracksWithHealth(_ isOn: Bool) {
        userChoseTracking = true
        followsTrackingDefault = false
        if isOn, let healthSource {
            tracking = .automaticWhenAuthorized
            trackingSource = healthSource.id
        } else {
            tracking = .manual
        }
    }

    /// The switch under "More options", for any automatic source.
    public func setTracksAutomatically(_ isOn: Bool) {
        userChoseTracking = true
        followsTrackingDefault = false
        tracking = isOn ? .automaticWhenAuthorized : .manual
    }

    /// Asks the system for Health access. Only ever called from the button on this goal.
    public func connectAppleHealth() async {
        guard !isConnectingHealth, healthSource != nil else { return }
        isConnectingHealth = true
        defer { isConnectingHealth = false }
        // Only this reading's own Health type is requested, never the whole of Health.
        if let source = healthSource {
            await TrackingCoordinator(dependencies: dependencies).connect(source.id)
        }
        healthStatus = await currentHealthStatus(TrackingCoordinator(dependencies: dependencies))
        if isHealthConnected {
            setTracksWithHealth(true)
        }
    }

    func clearHealthGoal() {
        healthKind = nil
        weightSetup = WeightSetupDraft()
    }

    func selectHealthGoal(_ kind: HealthGoalKind) async {
        guard !isEditing else { return }
        let suggestion = kind.commitment
        let goal = suggestion.makeGoal(ownerID: ownerID, now: now())
        title = goal.title
        category = kind.category
        visibility = .private
        healthKind = kind
        switch goal.target.metric {
        case .completion: metricKind = .completion
        case .duration: metricKind = .duration
        case let .count(unit): metricKind = .count
            unitLabel = unit
        case let .quantity(unit): metricKind = .quantity
            unitLabel = unit
        }
        targetText = suggestion.suggested.formatted(.number.grouping(.never))
        cadence = suggestion.cadence == .weekly ? .weekly : .daily
        deadline = nil
        if kind.isWeightManagement, let profile = await dependencies.healthRecords.profile(for: ownerID), healthKind == kind {
            weightSetup.ageBand = profile.ageBand == .undisclosed ? nil : profile.ageBand
            weightSetup.weightUnit = profile.weightUnit
            weightSetup.heightUnit = profile.heightUnit
        }
        shapeChanged()
    }

    /// Call when the goal's area, measure or unit changes: the source is kept valid, and a new goal
    /// nobody has set tracking on follows what is connected.
    public func shapeChanged() {
        reconcileTrackingSource()
        applyTrackingDefault()
    }

    /// How InIt suggests this goal is tracked, from what it measures and its name (`TrackingSuggestion`).
    public var trackingSuggestion: TrackingSuggestion {
        TrackingSuggestion.suggested(among: suitableSources.map(\.id), title: title)
    }

    /// A new goal follows the suggestion until the person chooses: Apple Health when it is already
    /// connected and a reading fits, the focus timer for focused time, otherwise check-ins by hand.
    /// Nothing is requested here, and an existing goal or a choice the person made is never overridden.
    private func applyTrackingDefault() {
        guard !isEditing, !userChoseTracking else { return }
        let source: TrackingSourceID? = switch trackingSuggestion {
        case let .appleHealth(health): isHealthConnected ? health : nil
        case .focusTimer: .focusTimer
        case .manual: nil
        }
        if let source {
            guard tracking == .manual || followsTrackingDefault else { return }
            followsTrackingDefault = true
            tracking = .automaticWhenAuthorized
            trackingSource = source
        } else if followsTrackingDefault {
            followsTrackingDefault = false
            tracking = .manual
        }
    }

    /// Ways other than Apple Health this goal can be counted (the focus timer). Offered on the form
    /// as one menu when Apple Health has nothing for it.
    public var otherTrackingSources: [TrackingSource] {
        suitableSources.filter { $0.permission != .health }
    }

    /// The source the goal would be saved with, or `nil` for check-ins by hand.
    public var chosenTrackingSource: TrackingSource? {
        resolvedTrackingSource.flatMap(TrackingSource.source)
    }

    /// The menu on the form: a source, or `nil` for check-ins by hand. The person's own choice from then on.
    public func chooseTracking(_ source: TrackingSourceID?) {
        userChoseTracking = true
        followsTrackingDefault = false
        if let source, suitableSources.contains(where: { $0.id == source }) {
            tracking = .automaticWhenAuthorized
            trackingSource = source
        } else {
            tracking = .manual
        }
    }

    // MARK: The gym

    /// Whether a visit to a saved gym could count for a goal of this shape.
    public var canCountGymVisits: Bool {
        GymPickup.suits(metric: currentMetric, category: category)
    }

    /// Whether visits count toward this goal. Until the person says, a new goal that is plainly
    /// about the gym counts them and any other goal does not: a run is not a gym visit.
    public var countsGymVisits: Bool {
        get { gymPickupChoice ?? (!isEditing && Self.soundsLikeGym(title)) }
        set { gymPickupChoice = newValue }
    }

    /// Visits are counted for the goal exactly as it would be saved now.
    public var isCountingGymVisits: Bool {
        canCountGymVisits && countsGymVisits && !gymLocations.isEmpty && tracksWithHealth && trackingSource == .healthWorkouts
    }

    public var canAddGym: Bool {
        gymLocations.count < GymSettings.maximumLocations
    }

    /// One honest line about whether a visit can actually be noticed right now.
    public var gymStatusLine: String? {
        guard !gymLocations.isEmpty else { return nil }
        guard let locationStatus else { return "This build can't notice visits. Check-ins by hand count just the same." }
        switch locationStatus {
        case .authorized, .requested: return "Milo counts a visit after 20 minutes there, while InIt is open."
        case .notDetermined: return "Allow location so Milo can notice when you're there."
        case .denied: return "Location is off for InIt in Settings, so visits can't be noticed. Check-ins still count."
        case .restricted: return "Location is restricted on this device, so visits can't be noticed."
        case let .unavailable(reason): return reason
        }
    }

    public var canAskForLocation: Bool {
        !gymLocations.isEmpty && (locationStatus?.canAsk ?? false)
    }

    /// The goal is plainly about the gym, going by its name.
    public var looksLikeGymGoal: Bool {
        Self.soundsLikeGym(title)
    }

    static func soundsLikeGym(_ title: String) -> Bool {
        let text = title.lowercased()
        return ["gym", "lift", "weights", "strength", "workout", "work out"].contains { text.contains($0) }
    }

    public func searchGyms() async {
        let text = gymQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else {
            gymResults = []
            gymSearchMessage = nil
            return
        }
        guard let places = dependencies.tracking.places else {
            gymSearchMessage = "Place search isn't available in this build."
            return
        }
        isSearchingGym = true
        defer { isSearchingGym = false }
        do {
            gymResults = try await places.search(text)
            gymSearchMessage = gymResults.isEmpty ? "No places found for \"\(text)\"." : nil
        } catch {
            gymResults = []
            gymSearchMessage = "Couldn't search right now. Check your connection and try again."
        }
    }

    /// Saves the place on this device and counts visits for this goal. Saving a gym is the ask to
    /// notice visits there, so this is also the one moment the system is asked for location.
    public func addGym(_ place: PlaceResult) async {
        var settings = await trackingStore.gymSettings()
        guard settings.locations.count < GymSettings.maximumLocations,
              !settings.locations.contains(where: { $0.name == place.name && $0.latitude == place.latitude }) else { return }
        settings.locations.append(GymLocation(name: place.name, latitude: place.latitude, longitude: place.longitude))
        await trackingStore.saveGymSettings(settings)
        gymLocations = await trackingStore.gymSettings().locations
        gymResults = []
        gymQuery = ""
        gymSearchMessage = nil
        gymPickupChoice = true
        await allowLocation()
    }

    public func removeGym(_ location: GymLocation) async {
        var settings = await trackingStore.gymSettings()
        settings.locations.removeAll { $0.id == location.id }
        await trackingStore.saveGymSettings(settings)
        gymLocations = await trackingStore.gymSettings().locations
        await dependencies.tracking.gymMonitor?.monitor(gymLocations)
    }

    /// Asks for location if it has never been asked, then starts watching the saved places.
    public func allowLocation() async {
        guard let monitor = dependencies.tracking.gymMonitor else {
            locationStatus = nil
            return
        }
        var status = await monitor.authorization()
        if status.canAsk {
            status = await monitor.requestAuthorization()
        }
        locationStatus = status
        if status.mayHaveAccess {
            await monitor.monitor(gymLocations)
        }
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
        return metricKind == .duration ? value * durationUnit.baseFactor : value
    }

    /// Distance goals can be typed in kilometers, miles or meters.
    public var distanceUnit: TargetUnit? {
        metricKind == .quantity ? TargetUnit.distanceUnit(forLabel: unitLabel) : nil
    }

    /// What was typed before the last unit switch, so switching straight back restores it exactly
    /// instead of showing a rounded round trip (5 km, 3.11 mi, 5 km).
    @ObservationIgnored private var unitSwitchOrigin: (unit: TargetUnit, text: String, shown: String)?

    private func carryAcross(from current: TargetUnit, to unit: TargetUnit) {
        if let origin = unitSwitchOrigin, origin.unit == unit, targetText == origin.shown {
            targetText = origin.text
            unitSwitchOrigin = nil
            return
        }
        let typed = targetText
        if let value = Double(typed.replacingOccurrences(of: ",", with: "")), let converted = current.convert(value, to: unit) {
            targetText = TargetUnit.display(converted)
            unitSwitchOrigin = (current, typed, targetText)
        }
    }

    /// Switches the unit and carries the number across, so "5 km" becomes "3.11 mi" rather than "5 mi".
    public func setDistanceUnit(_ unit: TargetUnit) {
        guard let current = distanceUnit, unit.dimension == .distance, unit != current else { return }
        carryAcross(from: current, to: unit)
        unitLabel = unit.label
        shapeChanged()
    }

    /// Switches between minutes and hours, carrying the number across.
    public func setDurationUnit(_ unit: TargetUnit) {
        guard unit.dimension == .time, unit != durationUnit else { return }
        carryAcross(from: durationUnit, to: unit)
        durationUnit = unit
    }

    /// A ceiling needs an amount to stay under, so it isn't offered for a yes/no goal.
    public var canSetBound: Bool {
        metricKind != .completion && healthKind == nil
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
        if let issue = targetIssue {
            validationMessage = issue
            return false
        }
        if cadence == .total, let deadline, deadline < Calendar.autoupdatingCurrent.startOfDay(for: now()) {
            validationMessage = "Pick a deadline in the future."
            return false
        }
        if cadence == .daily, dayPattern == .chosenDays, weekdays.isEmpty {
            validationMessage = "Pick at least one day of the week."
            return false
        }
        if cadence != .total, let endDate, endDate < (startDate ?? existing?.startDate ?? now()) {
            validationMessage = "The end date needs to be after the start."
            return false
        }
        validationMessage = nil
        return true
    }

    /// A target that can't be met by its nature: more time than the period holds, or part of an occasion.
    var targetIssue: String? {
        guard let value = targetValue else { return nil }
        if metricKind == .duration {
            let limit: (seconds: Double, words: String)? = switch cadence {
            case .daily: (86_400, "A day only has 24 hours.")
            case .weekly: (7 * 86_400, "A week only has 168 hours.")
            case .monthly: (31 * 86_400, "A month only has 744 hours.")
            case .total: nil
            }
            if let limit, value > limit.seconds {
                return limit.words
            }
        }
        if metricKind == .count, value.truncatingRemainder(dividingBy: 1) != 0 {
            return "Use a whole number of times."
        }
        return nil
    }

    // MARK: Schedule

    /// The schedule as the goal would be saved with it now.
    public var schedule: GoalSchedule {
        let isDaily = cadence == .daily
        return GoalSchedule(
            weekdays: isDaily && dayPattern == .chosenDays ? weekdays : [],
            dayInterval: isDaily && dayPattern == .everyFewDays ? dayInterval : nil,
            // A one-time goal ends at its deadline; everything else may have a last day.
            endDate: cadence == .total ? nil : endDate,
            reminders: reminders,
            timeZoneIdentifier: timeZoneIdentifier
        )
    }

    /// The device's zone, when the goal is counted in a different one.
    public var deviceTimeZoneIfDifferent: TimeZone? {
        let device = TimeZone.autoupdatingCurrent
        return device.identifier == timeZoneIdentifier ? nil : device
    }

    /// "New York time", for the zone the goal's days are counted in.
    public var timeZoneName: String {
        Self.name(of: TimeZone(identifier: timeZoneIdentifier) ?? .autoupdatingCurrent)
    }

    static func name(of zone: TimeZone) -> String {
        let city = zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") }
        return "\(city ?? zone.identifier) time"
    }

    /// Counts the goal's days in the device's current time zone from now on.
    public func useDeviceTimeZone() {
        timeZoneIdentifier = TimeZone.autoupdatingCurrent.identifier
    }

    public func toggleWeekday(_ weekday: Int) {
        if weekdays.contains(weekday) {
            weekdays.remove(weekday)
        } else {
            weekdays.insert(weekday)
        }
    }

    public var canAddReminder: Bool {
        reminders.count < GoalSchedule.maximumReminders
    }

    /// Adds a reminder time. Adding the first one is the moment the system is asked whether
    /// notifications are allowed; a refusal keeps the time on the goal and is said on screen.
    public func addReminder(hour: Int, minute: Int) async {
        let time = ReminderTime(hour: hour, minute: minute)
        guard canAddReminder, !reminders.contains(time) else { return }
        reminders = (reminders + [time]).sorted()
        guard let scheduler = dependencies.reminders else {
            reminderAuthorization = nil
            return
        }
        var status = await scheduler.authorization()
        if status.canAsk {
            status = await scheduler.requestAuthorization()
        }
        reminderAuthorization = status
    }

    public func removeReminder(_ time: ReminderTime) {
        reminders.removeAll { $0 == time }
    }

    /// One honest line about whether the reminders on this goal will actually arrive.
    public var reminderNote: String? {
        guard !reminders.isEmpty else { return nil }
        switch reminderAuthorization {
        case nil, .unavailable: return "This build can't deliver reminders. The times are saved with the goal."
        case .denied: return "Notifications are off for InIt in Settings, so these won't arrive until they're on."
        case .notDetermined: return "You'll be asked to allow notifications."
        case .authorized: return "Only on days this goal is scheduled, and not once it's done."
        }
    }

    /// "Mon, Wed, Fri", "ends Dec 31", "2 reminders": what the schedule adds, for the summary row.
    public var scheduleSummary: [String] {
        var parts: [String] = []
        if cadence == .daily {
            switch dayPattern {
            case .everyDay: break
            case .chosenDays:
                let symbols = Calendar.autoupdatingCurrent.shortWeekdaySymbols
                parts.append((1 ... 7).filter(weekdays.contains).map { symbols[$0 - 1] }.joined(separator: " "))
            case .everyFewDays: parts.append("every \(dayInterval) days")
            }
        }
        if cadence != .total, let endDate {
            parts.append("ends \(endDate.formatted(date: .abbreviated, time: .omitted))")
        }
        if !reminders.isEmpty {
            parts.append(reminders.count == 1 ? "1 reminder" : "\(reminders.count) reminders")
        }
        return parts
    }

    public func buildGoal() -> Goal? {
        guard validate(), let value = targetValue else { return nil }
        if let direction = healthKind?.weightDirection, let issue = weightSetup.issue(for: direction) {
            validationMessage = issue
            return nil
        }
        let metric: GoalMetric = switch metricKind {
        case .count: .count(unitLabel: unitLabel.trimmingCharacters(in: .whitespaces))
        case .duration: .duration
        case .quantity: .quantity(unitLabel: unitLabel.trimmingCharacters(in: .whitespaces))
        case .completion: .completion
        }
        let goalCadence: GoalCadence = switch cadence {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .total: .total(deadline: deadline)
        }
        // An edit keeps the goal's own choice about counting days; a new goal takes the default for its unit.
        let target = GoalTarget(
            metric: metric, value: value, cadence: goalCadence, bound: canSetBound ? bound : .atLeast,
            countsOncePerDay: existing.map(\.target.countsOncePerDay)
        )
        if var goal = existing {
            if goal.target != target {
                // Earlier periods keep the verdict of the target they had (ADR 0032).
                goal.targetSince = now()
            }
            goal.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            goal.detail = detail.isEmpty ? nil : detail
            goal.category = category
            goal.target = target
            goal.visibility = visibility
            goal.sharesProgress = sharesProgress
            goal.matchingConsent = matchingConsent
            goal.tracking = tracking
            if goal.trackingSource != resolvedTrackingSource {
                // A different source starts from now: what the old one already counted stays counted once.
                goal.trackingSince = resolvedTrackingSource == nil ? nil : now()
            }
            goal.trackingSource = resolvedTrackingSource
            if let startDate {
                goal.startDate = startDate
            }
            // A goal that never had a schedule and still doesn't need one stays without one, so it
            // goes on following the device as it always has.
            let edited = schedule
            let unchangedDefault = goal.schedule == nil
                && GoalSchedule(
                    weekdays: edited.weekdays,
                    dayInterval: edited.dayInterval,
                    endDate: edited.endDate,
                    reminders: edited.reminders
                )
                .isDefault
                && edited.timeZoneIdentifier == TimeZone.autoupdatingCurrent.identifier
            goal.schedule = unchangedDefault ? nil : edited
            return goal
        }
        return Goal(
            id: newGoalID,
            ownerID: ownerID,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            detail: detail.isEmpty ? nil : detail,
            category: healthKind?.category ?? category,
            target: target,
            visibility: healthKind == nil ? visibility : .private,
            tracking: tracking,
            trackingSource: resolvedTrackingSource,
            healthKind: healthKind,
            createdAt: now(),
            startDate: startDate,
            // A new goal remembers the time zone it was made in, so its days stay its days.
            schedule: schedule,
            sharesProgress: sharesProgress,
            matchingConsent: matchingConsent
        )
    }

    private func saveWeightPlan(for goal: Goal, direction: WeightDirection) async {
        let date = now()
        let draft = weightSetup
        var profile = await dependencies.healthRecords.profile(for: ownerID) ?? HealthProfile()
        profile.ageBand = draft.ageBand
        profile.weightUnit = draft.weightUnit
        profile.heightUnit = draft.heightUnit
        if let height = draft.centimeters {
            profile.heightCentimeters = height
            profile.heightProvenance = .manual
        }
        profile.updatedAt = date
        await dependencies.healthRecords.setProfile(profile, for: ownerID)

        let target = draft.targetKilograms ?? (direction == .maintain && draft.mode == .weightTarget ? draft.currentKilograms : nil)
        let band = target.map { draft.bandKilograms ?? WeightPlanRules.maintenanceBand(around: $0) }
        await dependencies.healthRecords.save(WeightPlan(
            goalID: goal.id, ownerID: ownerID, direction: direction, mode: draft.mode,
            startKilograms: draft.currentKilograms, goalKilograms: target,
            maintenanceBandKilograms: direction == .maintain ? band : nil,
            frequency: draft.frequency, createdAt: date
        ))
        if let weight = draft.currentKilograms {
            try? await dependencies.healthRecords.save(
                WeightMeasurement(ownerID: ownerID, kilograms: weight, measuredAt: date, provenance: .manual, createdAt: date),
                now: date
            )
        }
    }

    /// Saves and returns the goal, or nil when validation failed or a similar goal needs the person's decision
    /// first (`similarGoal`).
    public func save() async -> Goal? {
        guard let goal = buildGoal() else { return nil }
        isSaving = true
        defer { isSaving = false }
        if !isEditing {
            // Its own commitments (saved by an earlier attempt that partly failed) are not rivals.
            let others = await loadActiveGoals().filter { $0.objectiveID != goal.id }
            if let similar = GoalSimilarity.similar(to: goal, among: others).first(where: { $0.id != acceptedSimilarID }) {
                similarGoal = similar
                return nil
            }
        }
        do {
            try await repository.save(goal)
            await AchievementEventPublisher(dependencies: dependencies).goalCreated(goal)
            guard await saveChosenCommitments(toward: goal) else {
                // The goal is saved; saving again finishes the commitments without duplicating any (stable ids).
                validationMessage = "Some of the picked goals couldn't be added. Tap Create goal to try again."
                return nil
            }
            if let direction = healthKind?.weightDirection {
                await saveWeightPlan(for: goal, direction: direction)
            }
            var settings = await trackingStore.gymSettings()
            var changed = false
            if asksWorkoutPlace, let workoutPlace, settings.preference != workoutPlace {
                settings.preference = workoutPlace
                changed = true
            }
            // Which goals count gym visits is kept with the places, on this device.
            let counts = GymPickup.applies(to: goal) && countsGymVisits && !settings.locations.isEmpty
            if settings.countsVisits(for: goal.id) != counts {
                settings.setCountsVisits(counts, for: goal.id)
                changed = true
            }
            if changed {
                await trackingStore.saveGymSettings(settings)
            }
            await GoalReminderService(dependencies: dependencies).refresh(goal)
            // Publish (or withdraw) what this goal lets friends discover, now that it is saved.
            await GoalMatchingService(dependencies: dependencies).sync(goal)
            NotificationEventBridge.shared.confirm(MicroFeedback("Goal saved.", symbolName: "checkmark", tone: .saved))
            return goal
        } catch {
            validationMessage = "Couldn't save the goal. Please try again."
            return nil
        }
    }

    private func loadActiveGoals() async -> [Goal] {
        await ((try? repository.goals(ownedBy: ownerID)) ?? []).filter { !$0.isArchived && $0.id != existing?.id }
    }

    private func recognizeObjective() {
        guard !isEditing, offersObjectives, !objectiveDismissed else { return }
        var found = GoalObjective.recognize(title)
        // Picking a specialised health setup replaces the name; keep the suggestions it belongs to.
        if found == nil, let healthKind, let current = objective, current.healthKind == healthKind {
            found = current
        }
        guard found != objective else { return }
        objective = found
        if let found, category == .other {
            category = found.category
        }
        chosenRecommendations = []
        refreshRecommendations()
    }

    private func refreshRecommendations() {
        recommendations = objective?.recommendations(ownerID: ownerID, existing: activeGoals, now: now()) ?? []
    }

    public func toggleRecommendation(_ id: String) {
        if chosenRecommendations.contains(id) {
            chosenRecommendations.remove(id)
        } else if recommendations.contains(where: { $0.id == id }) {
            chosenRecommendations.insert(id)
        }
    }

    /// "Not now": the goal is made on its own, with no suggestions.
    public func dismissObjective() {
        objectiveDismissed = true
        objective = nil
        recommendations = []
        chosenRecommendations = []
    }

    /// Opens the specialised weight setup the objective suits (optional current and target weight).
    public func setUpObjectiveHealthPlan() async {
        guard let kind = objective?.healthKind else { return }
        await selectHealthGoal(kind)
    }

    /// The person chose to create this goal next to `similar`.
    public func createSeparately(alongside similar: Goal) async -> Goal? {
        acceptedSimilarID = similar.id
        similarGoal = nil
        return await save()
    }

    public func dismissSimilar() {
        similarGoal = nil
    }

    /// An editor for the similar goal, so the person can change it instead of adding another. Takes the goal the dialog
    /// presented, because the dialog may clear `similarGoal` before its button runs.
    public func editor(forSimilar similar: Goal) -> GoalEditorViewModel {
        GoalEditorViewModel(dependencies: dependencies, goal: similar, now: now)
    }

    /// Adds the commitments the person picked, each linked to `objectiveGoal`. An existing goal that already covers
    /// one is linked rather than duplicated; its target and progress are untouched.
    /// Returns false when any could not be saved; calling again is safe, because each commitment's id is derived from
    /// the objective and the suggestion.
    private func saveChosenCommitments(toward objectiveGoal: Goal) async -> Bool {
        guard !isEditing, offersObjectives else { return true }
        let coordinator = TrackingCoordinator(dependencies: dependencies)
        var allSaved = true
        for recommendation in recommendations where chosenRecommendations.contains(recommendation.id) {
            if let existing = recommendation.existing {
                // Read it again: it may have changed since the form opened. Only the link is written, and a goal
                // already working toward another objective keeps that link.
                guard var linked = try? await repository.goal(id: existing.id) else {
                    allSaved = false
                    continue
                }
                guard linked.objectiveID == nil || linked.objectiveID == objectiveGoal.id else { continue }
                linked.objectiveID = objectiveGoal.id
                do {
                    try await repository.save(linked)
                } catch {
                    allSaved = false
                }
                continue
            }
            let id = GoalID(StableID.uuid("objective-commitment|\(objectiveGoal.id)|\(recommendation.id)"))
            if await (try? repository.goal(id: id)) != nil {
                continue
            }
            var goal = recommendation.suggestion.makeGoal(ownerID: ownerID, now: now())
            goal = Goal(
                id: id, ownerID: goal.ownerID, title: goal.title, category: goal.category, target: goal.target,
                objectiveID: objectiveGoal.id, createdAt: goal.createdAt
            )
            // Like any new goal: filled in by Apple Health when that reading is already connected.
            let healthSource = TrackingImporter.suitableSources(metric: goal.target.metric, category: goal.category)
                .compactMap(TrackingSource.source).first { $0.permission == .health }
            if let healthSource, let status = await coordinator.status(for: healthSource.id), status.isEnabled,
               status.authorization.mayHaveAccess {
                goal.tracking = .automaticWhenAuthorized
                goal.trackingSource = healthSource.id
                goal.trackingSince = now()
            }
            do {
                try await repository.save(goal)
                await AchievementEventPublisher(dependencies: dependencies).goalCreated(goal)
                await GoalReminderService(dependencies: dependencies).refresh(goal)
            } catch {
                allSaved = false
            }
        }
        return allSaved
    }

    static func format(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(value)) : String(value)
    }
}
