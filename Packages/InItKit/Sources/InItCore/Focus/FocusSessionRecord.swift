import Foundation

/// One finished focus session, kept for history, rewards and Wrapped. Written once: the id comes from the person and the
/// start time, so saving it again after a failure replaces it instead of adding a second.
public struct FocusSessionRecord: Identifiable, Sendable, Codable, Hashable {
    public let id: UUID
    public let ownerID: UserID
    public let kind: FocusPlan.Kind
    public let startedAt: Date
    public let endedAt: Date
    public let focusedSeconds: TimeInterval
    public let breakSeconds: TimeInterval
    /// The commitment it counted toward, if the person chose one.
    public let goalID: GoalID?
    public let environment: FocusEnvironment
    public let roomID: FocusRoomID?
    /// Others who were in the room at some point. Names are looked up when shown; never stored.
    public let companions: [UserID]
    /// Seconds of this person's focus during which at least one other person was also focusing.
    public let togetherSeconds: TimeInterval
    /// The plan ran to its end (an open-ended session, or one stopped early, is `false`).
    public let completedPlan: Bool

    public static let minimumRecordedSeconds: TimeInterval = 60

    public init(
        ownerID: UserID, kind: FocusPlan.Kind, startedAt: Date, endedAt: Date, focusedSeconds: TimeInterval,
        breakSeconds: TimeInterval = 0, goalID: GoalID? = nil, environment: FocusEnvironment = .cozyStudy,
        roomID: FocusRoomID? = nil, companions: [UserID] = [], togetherSeconds: TimeInterval = 0, completedPlan: Bool = false
    ) {
        id = StableID.uuid("focus-record|\(ownerID.rawValue.uuidString)|\(Int(startedAt.timeIntervalSince1970))")
        self.ownerID = ownerID
        self.kind = kind
        self.startedAt = startedAt
        self.endedAt = max(endedAt, startedAt)
        self.focusedSeconds = max(0, focusedSeconds)
        self.breakSeconds = max(0, breakSeconds)
        self.goalID = goalID
        self.environment = environment
        self.roomID = roomID
        self.companions = companions
        self.togetherSeconds = min(max(0, togetherSeconds), max(0, focusedSeconds))
        self.completedPlan = completedPlan
    }

    public var isShared: Bool {
        !companions.isEmpty
    }

    /// A session counts for history only if it lasted at least a minute.
    public var counts: Bool {
        focusedSeconds >= Self.minimumRecordedSeconds
    }
}

public protocol FocusHistoryStoring: Sendable {
    func records(for owner: UserID) async -> [FocusSessionRecord]
    /// Idempotent by record id.
    func save(_ record: FocusSessionRecord) async
    func removeAll(for owner: UserID) async
}

public actor InMemoryFocusHistory: FocusHistoryStoring {
    private var byID: [UUID: FocusSessionRecord] = [:]

    public init(_ records: [FocusSessionRecord] = []) {
        byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    }

    public func records(for owner: UserID) -> [FocusSessionRecord] {
        byID.values.filter { $0.ownerID == owner }.sorted { $0.startedAt < $1.startedAt }
    }

    public func save(_ record: FocusSessionRecord) {
        byID[record.id] = record
    }

    public func removeAll(for owner: UserID) {
        byID = byID.filter { $0.value.ownerID != owner }
    }
}
