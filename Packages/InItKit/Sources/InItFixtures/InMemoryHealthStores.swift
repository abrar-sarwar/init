import Foundation
import InItCore

/// In-memory body measurements, health profiles and weight plans for previews and tests.
public actor InMemoryHealthRecordsRepository: HealthRecordsRepository {
    private var book: HealthRecordsBook

    public init(book: HealthRecordsBook = HealthRecordsBook()) {
        self.book = book
    }

    public func measurements(for user: UserID) async -> [WeightMeasurement] {
        book.measurements(for: user)
    }

    public func save(_ measurement: WeightMeasurement, now: Date) async throws {
        try book.save(measurement, now: now)
    }

    public func deleteMeasurement(id: UUID, owner: UserID) async throws {
        try book.delete(id: id, owner: owner)
    }

    public func importHealthMeasurements(_ incoming: [WeightMeasurement], for user: UserID, calendar: Calendar, now: Date) async -> Int {
        book.importHealth(incoming, for: user, calendar: calendar, now: now)
    }

    public func lastHealthImport(for user: UserID) async -> Date? {
        book.lastHealthImport[user.description]
    }

    public func profile(for user: UserID) async -> HealthProfile? {
        book.profiles[user.description]
    }

    public func setProfile(_ profile: HealthProfile, for user: UserID) async {
        book.profiles[user.description] = profile
    }

    public func plans(for user: UserID) async -> [WeightPlan] {
        book.plans.filter { $0.ownerID == user }
    }

    public func plan(for goalID: GoalID) async -> WeightPlan? {
        book.plan(for: goalID)
    }

    public func save(_ plan: WeightPlan) async {
        book.save(plan)
    }
}

/// In-memory reward state for previews and tests. Nothing survives the process, so a preview can
/// never credit a day or unlock an outfit on a real account.
public actor InMemoryRewardRepository: RewardRepository {
    private var book: RewardBook

    public init(book: RewardBook = RewardBook()) {
        self.book = book
    }

    public func account(for user: UserID) async -> RewardAccount {
        book.account(for: user)
    }

    @discardableResult
    public func credit(_ days: [CostumeTrackID: Set<DayKey>], to user: UserID, today: DayKey, now: Date) async -> RewardCredit {
        book.update(user) { $0.credit(days, today: today, now: now) }
    }

    public func issueEntitlement(track: CostumeTrackID, outfitID: String, to user: UserID, now: Date) async -> CostumeEntitlement? {
        book.update(user) { $0.issue(track: track, outfitID: outfitID, now: now) }
    }

    public func markCelebrated(track: CostumeTrackID, for user: UserID, at date: Date) async {
        book.update(user) { $0.markCelebrated(track: track, at: date) }
    }

    public func markCelebrated(goal: GoalID, for user: UserID) async -> Bool {
        book.update(user) { $0.markCelebrated(goal: goal) }
    }

    public func markLegacyWardrobeChecked(for user: UserID) async -> Bool {
        book.update(user) { $0.markLegacyWardrobeChecked() }
    }
}

/// A scripted Apple Health for body measurements: what a test or preview says it holds, it holds.
public actor ScriptedBodyMeasurementReader: BodyMeasurementReading {
    private var status: TrackingAuthorization
    private let weights: [WeightMeasurement]
    private let height: Double?
    public private(set) var requests = 0

    public init(
        authorization: TrackingAuthorization = .notDetermined,
        weights: [WeightMeasurement] = [],
        heightCentimeters: Double? = nil
    ) {
        status = authorization
        self.weights = weights
        height = heightCentimeters
    }

    public func authorization() async -> TrackingAuthorization {
        status
    }

    public func requestAuthorization() async -> TrackingAuthorization {
        requests += 1
        if status.canAsk {
            status = .requested
        }
        return status
    }

    public func weights(for user: UserID, in interval: DateInterval, now: Date) async throws -> [WeightMeasurement] {
        guard status.mayHaveAccess else { throw TrackingError.notAuthorized }
        // Health holds readings for the device, not for an InIt account: whoever asks gets them as theirs.
        return weights.filter { $0.measuredAt >= interval.start && $0.measuredAt < interval.end && $0.measuredAt <= now }
            .sorted { $0.measuredAt < $1.measuredAt }
            .map {
                WeightMeasurement(
                    id: $0.id, ownerID: user, kilograms: $0.kilograms, measuredAt: $0.measuredAt, provenance: $0.provenance,
                    note: $0.note, createdAt: $0.createdAt
                )
            }
    }

    public func latestHeightCentimeters() async throws -> Double? {
        guard status.mayHaveAccess else { throw TrackingError.notAuthorized }
        return height
    }
}

public extension DevelopmentFixtures {
    /// ⚠️ Test double: a scripted Apple Health holding a height and a few weights for the signed-in
    /// fixture account. Used by UI tests, where the system permission sheet can't be driven.
    static func scriptedBodyMeasurements(now: Date) -> ScriptedBodyMeasurementReader {
        let weights = [(21, 82.4), (14, 81.9), (7, 81.6), (1, 81.2)].map { daysAgo, kilograms in
            WeightMeasurement(
                id: StableID.uuid("fixture.body-mass|\(daysAgo)"),
                ownerID: currentUserID,
                kilograms: kilograms,
                measuredAt: now.addingTimeInterval(-Double(daysAgo) * 86_400),
                provenance: .appleHealth(sampleID: "fixture-\(daysAgo)"),
                createdAt: now
            )
        }
        return ScriptedBodyMeasurementReader(weights: weights, heightCentimeters: 176)
    }
}
