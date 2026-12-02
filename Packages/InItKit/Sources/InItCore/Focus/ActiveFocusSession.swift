import Foundation

public enum FocusAudience: String, Sendable, Codable, CaseIterable, Hashable {
    /// Only the person. Works with no connection at all.
    case solo
    /// A room friends can join.
    case friends
    /// A room for one circle.
    case circle
    /// A room for the people they invite.
    case invited

    public var title: String {
        switch self {
        case .solo: "Just me"
        case .friends: "Friends can join"
        case .circle: "My circle"
        case .invited: "Invite only"
        }
    }
}

/// The session in progress on this device, saved so it survives a force quit.
public struct ActiveFocusSession: Sendable, Codable, Hashable {
    public var ownerID: UserID
    public var clock: FocusClock
    public var goalID: GoalID?
    public var environment: FocusEnvironment
    public var roomID: FocusRoomID?
    public var audience: FocusAudience
    public var circleID: CircleID?
    public var title: String
    /// The room was meant to exist but could not be opened (no connection). Retried when the connection returns.
    public var needsRoom: Bool

    public init(
        ownerID: UserID, clock: FocusClock, goalID: GoalID? = nil, environment: FocusEnvironment = .cozyStudy,
        roomID: FocusRoomID? = nil, audience: FocusAudience = .solo, circleID: CircleID? = nil, title: String = "", needsRoom: Bool = false
    ) {
        self.ownerID = ownerID
        self.clock = clock
        self.goalID = goalID
        self.environment = environment
        self.roomID = roomID
        self.audience = audience
        self.circleID = circleID
        self.title = title
        self.needsRoom = needsRoom
    }
}

public protocol ActiveFocusSessionStoring: Sendable {
    func load(for owner: UserID) -> ActiveFocusSession?
    func save(_ session: ActiveFocusSession?, for owner: UserID)
}

public final class InMemoryActiveFocusSessionStore: ActiveFocusSessionStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var sessions: [UserID: ActiveFocusSession] = [:]

    public init() {}

    public func load(for owner: UserID) -> ActiveFocusSession? {
        lock.withLock { sessions[owner] }
    }

    public func save(_ session: ActiveFocusSession?, for owner: UserID) {
        lock.withLock { sessions[owner] = session }
    }
}
