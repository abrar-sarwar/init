import Foundation

/// Identifies where automatic progress comes from. Raw strings so new integrations need no migration.
public struct TrackingSourceID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String {
        rawValue
    }

    public static let healthSteps = TrackingSourceID("healthkit.steps")
    public static let healthWorkouts = TrackingSourceID("healthkit.workouts")
    public static let healthWorkoutMinutes = TrackingSourceID("healthkit.workout-minutes")
    public static let healthDistance = TrackingSourceID("healthkit.walking-distance")
    public static let healthSleep = TrackingSourceID("healthkit.sleep")
    public static let healthActiveEnergy = TrackingSourceID("healthkit.active-energy")
    public static let healthExerciseMinutes = TrackingSourceID("healthkit.exercise-minutes")
    public static let healthFlightsClimbed = TrackingSourceID("healthkit.flights-climbed")
    public static let healthStandHours = TrackingSourceID("healthkit.stand-hours")
    public static let healthCyclingDistance = TrackingSourceID("healthkit.cycling-distance")
    public static let healthSwimmingDistance = TrackingSourceID("healthkit.swimming-distance")
    public static let healthMindfulMinutes = TrackingSourceID("healthkit.mindful-minutes")
    /// Read-only Activity ring progress, one reading per day (value / ring goal).
    public static let healthRingMove = TrackingSourceID("healthkit.ring-move")
    public static let healthRingExercise = TrackingSourceID("healthkit.ring-exercise")
    public static let healthRingStand = TrackingSourceID("healthkit.ring-stand")
    /// 1 on a day all three rings closed, 0 on a day a summary exists and they did not.
    public static let healthRingsClosed = TrackingSourceID("healthkit.rings-closed")
    /// Optional private insights. Off by default, one switch each, never shared.
    public static let insightRestingHeartRate = TrackingSourceID("healthkit.insight.resting-heart-rate")
    public static let insightHeartRateVariability = TrackingSourceID("healthkit.insight.hrv")
    public static let insightCardioFitness = TrackingSourceID("healthkit.insight.vo2-max")
    /// Workouts of one kind. Each workout counts once, and only if Health labels it that kind.
    public static func healthWorkouts(of category: WorkoutCategory) -> TrackingSourceID {
        TrackingSourceID("healthkit.workouts.\(category.rawValue)")
    }

    public static let gymAttendance = TrackingSourceID("location.gym")
    public static let focusTimer = TrackingSourceID("timer.focus")
}

public enum TrackingUnit: String, Sendable, Codable {
    case steps
    case seconds
    case meters
    case count
    case kilocalories
    /// A fraction of a daily goal (1 is the goal reached). Used for Activity ring progress.
    case ratio
    case beatsPerMinute
    case milliseconds
    case mlPerKgMin
}

/// Whether an event has reached the backend. In development everything stays `localOnly`.
public enum SyncStatus: String, Sendable, Codable {
    case localOnly
    case pending
    case synced
    case failed
}

/// One structured observation from a tracking source: "8,412 steps on Tuesday", "a 34 minute workout".
public struct TrackingEvent: Identifiable, Sendable, Codable, Hashable {
    public let id: UUID
    public let sourceID: TrackingSourceID
    /// Stable per source for the same real-world thing (a workout's id, a calendar day), so
    /// importing twice never double counts.
    public let dedupKey: String
    public var measurement: Double
    public let unit: TrackingUnit
    /// When the observation counts toward progress.
    public var timestamp: Date
    public var periodStart: Date
    public var periodEnd: Date
    public var evidence: EvidenceClassification
    public var syncStatus: SyncStatus
    /// True for clearly labelled sample data. Never presented as a real reading.
    public var isSample: Bool
    /// The InIt account that requested this Apple Health reading on the current device.
    public var healthOwnerID: UserID?

    public init(
        id: UUID = UUID(),
        sourceID: TrackingSourceID,
        dedupKey: String,
        measurement: Double,
        unit: TrackingUnit,
        timestamp: Date,
        periodStart: Date,
        periodEnd: Date,
        evidence: EvidenceClassification,
        syncStatus: SyncStatus = .localOnly,
        isSample: Bool = false,
        healthOwnerID: UserID? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.dedupKey = dedupKey
        self.measurement = measurement
        self.unit = unit
        self.timestamp = timestamp
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.evidence = evidence
        self.syncStatus = syncStatus
        self.isSample = isSample
        self.healthOwnerID = healthOwnerID
    }

    /// Identity for deduplication: the same source reporting the same thing.
    public var dedupIdentity: String {
        "\(sourceID.rawValue)|\(dedupKey)"
    }

    /// Keep cached readings separate across accounts and development fixtures without changing persisted progress IDs.
    var storageIdentity: String {
        "\(dedupIdentity)|\(healthOwnerID?.description ?? "")|\(isSample)"
    }
}

/// What a source needs from the system before it can run.
public enum TrackingPermission: String, Sendable, Codable {
    case none
    case health
    case location
}

public struct TrackingSource: Identifiable, Sendable, Hashable {
    public let id: TrackingSourceID
    public let title: String
    public let detail: String
    public let symbolName: String
    public let unit: TrackingUnit
    public let permission: TrackingPermission
    public let progressSource: ProgressSource

    public static let all: [TrackingSource] = [
        TrackingSource(
            id: .focusTimer, title: "Focus timer", detail: "Time you run with the in-app timer.",
            symbolName: "timer", unit: .seconds, permission: .none, progressSource: .timer
        ),
        TrackingSource(
            id: .healthSteps, title: "Steps", detail: "Daily step count from Apple Health.",
            symbolName: "figure.walk", unit: .steps, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthWorkouts, title: "Workouts", detail: "Each workout recorded in Apple Health counts once.",
            symbolName: "figure.run", unit: .count, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthWorkoutMinutes, title: "Workout time", detail: "Minutes of recorded workouts from Apple Health.",
            symbolName: "stopwatch", unit: .seconds, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthDistance, title: "Walking distance", detail: "Walking and running distance from Apple Health.",
            symbolName: "point.topleft.down.to.point.bottomright.curvepath", unit: .meters, permission: .health,
            progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthSleep, title: "Sleep", detail: "Time asleep from Apple Health.",
            symbolName: "bed.double", unit: .seconds, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .gymAttendance, title: "Gym visits", detail: "A visit counts when you spend 20 minutes at a place you saved.",
            symbolName: "mappin.and.ellipse", unit: .count, permission: .location, progressSource: .location
        ),
        TrackingSource(
            id: .healthActiveEnergy, title: "Active energy", detail: "Active energy burned, from Apple Health.",
            symbolName: "flame", unit: .kilocalories, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthExerciseMinutes, title: "Exercise minutes", detail: "Exercise minutes from Apple Health.",
            symbolName: "figure.highintensity.intervaltraining", unit: .seconds, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthFlightsClimbed, title: "Flights climbed", detail: "Flights of stairs climbed, from Apple Health.",
            symbolName: "figure.stairs", unit: .count, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthStandHours, title: "Stand hours", detail: "Hours you stood and moved, from Apple Health.",
            symbolName: "figure.stand", unit: .count, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthCyclingDistance, title: "Cycling distance", detail: "Distance cycled, from Apple Health.",
            symbolName: "bicycle", unit: .meters, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthSwimmingDistance, title: "Swimming distance", detail: "Distance swum, from Apple Health.",
            symbolName: "figure.pool.swim", unit: .meters, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthMindfulMinutes, title: "Mindful minutes", detail: "Mindfulness sessions from Apple Health.",
            symbolName: "brain.head.profile", unit: .seconds, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthRingMove, title: "Move ring", detail: "Move ring progress from the Activity summary in Apple Health.",
            symbolName: "flame.circle", unit: .ratio, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthRingExercise, title: "Exercise ring", detail: "Exercise ring progress from the Activity summary in Apple Health.",
            symbolName: "figure.run.circle", unit: .ratio, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthRingStand, title: "Stand ring", detail: "Stand ring progress from the Activity summary in Apple Health.",
            symbolName: "figure.stand", unit: .ratio, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .healthRingsClosed, title: "Closed all rings", detail: "A day counts when Move, Exercise and Stand were all closed.",
            symbolName: "circle.circle", unit: .count, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .insightRestingHeartRate, title: "Resting heart rate",
            detail: "Your daily resting heart rate, compared with your own usual.",
            symbolName: "heart", unit: .beatsPerMinute, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .insightHeartRateVariability, title: "Heart rate variability",
            detail: "Your daily heart rate variability (SDNN), compared with your own usual.",
            symbolName: "waveform.path.ecg", unit: .milliseconds, permission: .health, progressSource: .healthKit
        ),
        TrackingSource(
            id: .insightCardioFitness, title: "Cardio fitness", detail: "Your VO2 max estimate, compared with your own usual.",
            symbolName: "lungs", unit: .mlPerKgMin, permission: .health, progressSource: .healthKit
        ),
    ] + WorkoutCategory.allCases.map { category in
        TrackingSource(
            id: .healthWorkouts(of: category), title: "\(category.title) workouts",
            detail: "Each \(category.title.lowercased()) workout recorded in Apple Health counts once.",
            symbolName: category.symbolName, unit: .count, permission: .health, progressSource: .healthKit
        )
    }

    public static func source(_ id: TrackingSourceID) -> TrackingSource? {
        all.first { $0.id == id }
    }
}

// MARK: - Providers

public enum TrackingAvailability: Sendable, Hashable {
    case available
    /// The capability does not exist here (wrong device, simulator, missing entitlement). Shown as-is.
    case unsupported(reason: String)

    public var isAvailable: Bool {
        self == .available
    }
}

public enum TrackingAuthorization: Sendable, Hashable {
    case notDetermined
    case authorized
    /// The user has been asked. Used where the system does not reveal the answer (Health read access):
    /// absence of data must not be read as denial, or as zero activity.
    case requested
    case denied
    case restricted
    case unavailable(reason: String)

    /// Worth trying to read from.
    public var mayHaveAccess: Bool {
        self == .authorized || self == .requested
    }

    public var canAsk: Bool {
        self == .notDetermined
    }
}

/// Where the last read stopped, so the next one is incremental.
public struct TrackingAnchor: Sendable, Codable, Hashable {
    public var lastSync: Date
    public var lastDataSync: Date?
    /// Opaque provider token (for example an archived HealthKit query anchor).
    public var token: Data?

    public init(lastSync: Date, token: Data? = nil) {
        self.lastSync = lastSync
        self.token = token
    }
}

public struct TrackingBatch: Sendable, Hashable {
    public var events: [TrackingEvent]
    public var anchor: TrackingAnchor

    public init(events: [TrackingEvent], anchor: TrackingAnchor) {
        self.events = events
        self.anchor = anchor
    }
}

public enum TrackingError: Error, Sendable, Hashable, LocalizedError {
    case unsupportedSource
    case notAuthorized
    case readFailed(reason: String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSource: "This source isn't available here."
        case .notAuthorized: "Access hasn't been granted."
        case let .readFailed(reason): "Couldn't read new data. \(reason)"
        }
    }
}

/// Anything that can observe the world on the user's behalf. Implementations live outside InItCore
/// (HealthKit, Core Location, sample data); the core only ever sees `TrackingEvent`s.
public protocol AppleHealthAuthorizing: TrackingProvider {
    func healthAuthorizationStatus() async -> TrackingAuthorization
    func requestHealthAuthorization() async -> TrackingAuthorization
    /// Asks for access to only the readings these sources need, and to nothing else. With no
    /// sources there is nothing to ask for. HealthKit never says whether *reading* was refused, so
    /// a result of `.requested` means the question was asked, not that data will flow.
    func requestHealthAuthorization(for sources: [TrackingSourceID]) async -> TrackingAuthorization
}

public extension AppleHealthAuthorizing {
    /// Providers that can't scope a request ask for everything they read, as before.
    func requestHealthAuthorization(for _: [TrackingSourceID]) async -> TrackingAuthorization {
        await requestHealthAuthorization()
    }
}

public protocol TrackingProvider: Sendable {
    var sourceIDs: [TrackingSourceID] { get }
    /// True for sample-data providers. Their events are labelled and never called device-corroborated.
    var isFixture: Bool { get }
    func availability(for source: TrackingSourceID) async -> TrackingAvailability
    func authorization(for source: TrackingSourceID) async -> TrackingAuthorization
    /// Asks the system. Callers only invoke this from an explicit user action for a specific goal.
    func requestAuthorization(for source: TrackingSourceID) async -> TrackingAuthorization
    /// New or changed observations since `anchor`. No data is returned as no events, never as zeros.
    func events(for source: TrackingSourceID, since anchor: TrackingAnchor?, now: Date) async throws -> TrackingBatch
}

// MARK: - Storage

public struct FocusSession: Identifiable, Sendable, Codable, Hashable {
    public enum Mode: Sendable, Codable, Hashable {
        case stopwatch
        case countdown(seconds: TimeInterval)
    }

    public enum Outcome: String, Sendable, Codable {
        case logged
        case cancelled
    }

    public let id: UUID
    public let goalID: GoalID
    public let mode: Mode
    public let startedAt: Date
    public let endedAt: Date
    /// Time actually spent running (pauses excluded).
    public let seconds: TimeInterval
    public let outcome: Outcome
    /// The progress entry this session produced, when it was logged.
    public let entryID: ProgressEntryID?

    public init(
        id: UUID = UUID(),
        goalID: GoalID,
        mode: Mode,
        startedAt: Date,
        endedAt: Date,
        seconds: TimeInterval,
        outcome: Outcome,
        entryID: ProgressEntryID? = nil
    ) {
        self.id = id
        self.goalID = goalID
        self.mode = mode
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.seconds = seconds
        self.outcome = outcome
        self.entryID = entryID
    }
}

/// Device-local tracking state. Raw location visits live here and nowhere else: they are never
/// synced, shared with circles, or shown to sponsors.
public protocol TrackingStore: Sendable {
    /// Whose data this store reads and writes. Source switches, saved gyms and the visit log are per account.
    func bindAccount(_ userID: UserID?) async
    func events(source: TrackingSourceID) async -> [TrackingEvent]
    /// Inserts new events and updates changed ones, matched by source, observation identity and scope. Returns what changed.
    @discardableResult
    func upsert(_ events: [TrackingEvent]) async -> [TrackingEvent]
    func anchor(for source: TrackingSourceID) async -> TrackingAnchor?
    func setAnchor(_ anchor: TrackingAnchor?, for source: TrackingSourceID) async
    func gymSettings() async -> GymSettings
    func saveGymSettings(_ settings: GymSettings) async
    func visits() async -> [RegionVisit]
    func recordArrival(locationID: UUID, at date: Date) async
    func recordDeparture(locationID: UUID, at date: Date) async
    /// Closes an open visit whose departure time is unknown. It earns no attendance.
    func closeUncertainVisit(locationID: UUID) async
    func focusSessions(goalID: GoalID?) async -> [FocusSession]
    func append(_ session: FocusSession) async
    /// Development switch: read clearly labelled sample data instead of the real provider.
    func usesSampleData() async -> Bool
    func setUsesSampleData(_ value: Bool) async
    /// Whether this integration may be read and asked for. Device-local, per source.
    func isSourceEnabled(_ source: TrackingSourceID) async -> Bool
    func setSource(_ source: TrackingSourceID, enabled: Bool) async
    /// The last time this source was read without error, whether or not it had anything new.
    func lastSuccessfulSync(for source: TrackingSourceID) async -> Date?
    func recordSuccessfulSync(_ date: Date, for source: TrackingSourceID) async
    /// One source's sync as a single write: events, anchor (stored under `anchorKey`) and the time it last read.
    /// Also drops observations older than `TrackingStoreData.eventRetention`. Returns the events that changed.
    @discardableResult
    func recordSync(
        events: [TrackingEvent], anchor: TrackingAnchor?, anchorKey: TrackingSourceID, at date: Date, for source: TrackingSourceID
    ) async -> [TrackingEvent]
}

public extension TrackingStore {
    /// Tells the store whose data to read and write from now on (`nil` when nobody is signed in). Stores that
    /// keep one account's data per file ignore it; the device-local store keeps every account separate.
    func bindAccount(_ userID: UserID?) async {}

    @discardableResult
    func recordSync(
        events: [TrackingEvent], anchor: TrackingAnchor?, anchorKey: TrackingSourceID, at date: Date, for source: TrackingSourceID
    ) async -> [TrackingEvent] {
        let changed = await upsert(events)
        await setAnchor(anchor, for: anchorKey)
        await recordSuccessfulSync(date, for: source)
        return changed
    }
}

/// Providers that can tell the app when new data has arrived (HealthKit observer queries).
public protocol TrackingChangeObserving: Sendable {
    /// Yields each time the source reports new data. Ends when the consumer stops listening.
    func changes(for source: TrackingSourceID) -> AsyncStream<Void>
}
