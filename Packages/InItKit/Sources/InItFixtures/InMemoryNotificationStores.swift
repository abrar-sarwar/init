import Foundation
import InItCore

/// ⚠️ In-memory notification history for previews, tests and builds without local storage.
public actor InMemoryNotificationBookStore: NotificationBookStoring {
    private var books: [UserID: NotificationBook]

    public init(seed: [UserID: NotificationBook] = [:]) {
        books = seed
    }

    public func book(for userID: UserID) async -> NotificationBook {
        books[userID] ?? NotificationBook()
    }

    @discardableResult
    public func update<T: Sendable>(for userID: UserID, _ change: @Sendable (inout NotificationBook) -> T) async -> T {
        var book = books[userID] ?? NotificationBook()
        let result = change(&book)
        books[userID] = book
        return result
    }

    public func clear(for userID: UserID) async {
        books[userID] = nil
    }
}

/// ⚠️ A stand-in for the server's notification endpoints: records what was asked of it, per viewer.
public actor InMemoryNotificationRemote: NotificationRemoteServicing {
    public private(set) var stored: [UserID: [InItNotification]]
    public private(set) var devices: [String: UserID] = [:]
    public private(set) var savedPreferences: [UserID: NotificationPreferences] = [:]
    public private(set) var readMarks: [UserID: Set<String>] = [:]
    private let failing: Bool

    public init(stored: [UserID: [InItNotification]] = [:], failing: Bool = false) {
        self.stored = stored
        self.failing = failing
    }

    struct Offline: Error {}

    private func check() throws {
        if failing {
            throw Offline()
        }
    }

    public func recent(viewer: UserID) async throws -> [InItNotification] {
        try check()
        return stored[viewer] ?? []
    }

    public func markRead(_ ids: [String], viewer: UserID) async throws {
        try check()
        readMarks[viewer, default: []].formUnion(ids)
    }

    public func markAllRead(viewer: UserID) async throws {
        try check()
        readMarks[viewer, default: []].formUnion((stored[viewer] ?? []).map(\.id))
    }

    public func savePreferences(_ preferences: NotificationPreferences, timeZone: TimeZone, viewer: UserID) async throws {
        try check()
        savedPreferences[viewer] = preferences
    }

    /// Like the server: a token belongs to one account, and registering it again moves it.
    public func registerDevice(token: String, environment: PushEnvironment, appVersion: String, viewer: UserID) async throws {
        try check()
        devices[token] = viewer
    }

    public func unregisterDevice(token: String, viewer: UserID) async throws {
        try check()
        if devices[token] == viewer {
            devices[token] = nil
        }
    }
}

public extension DevelopmentFixtures {
    /// ⚠️ Sample notification history for previews and the development build. Fixed ids; times relative to `now`.
    static func sampleNotificationBook(now: Date) -> NotificationBook {
        var book = NotificationBook()
        let circle = memberCircles.first
        let samples: [InItNotification] = [
            InItNotification(
                id: "sample-friend-request", kind: .friendRequest, title: "Alex wants to lock in with you",
                body: "Say yes to see each other's progress.", artwork: .person(name: "Alex", avatarURL: nil),
                destination: .friends, createdAt: now.addingTimeInterval(-600), actions: [.acceptFriend, .declineFriend]
            ),
            InItNotification(
                id: "sample-circle-active", kind: .accountability,
                title: circle.map { "\($0.name) is on a roll" } ?? "Your circle is on a roll",
                body: "Three of your friends are getting it done.",
                artwork: circle.map { .circle(id: $0.id, name: $0.name) } ?? .symbol("person.3"),
                destination: circle.map { .circle($0.id) }, createdAt: now.addingTimeInterval(-3600), circleID: circle?.id,
                actions: [.cheer]
            ),
            InItNotification(
                id: "sample-shared-goal", kind: .sharedGoal, title: "Same goal. Different people.",
                body: "Two people near you are training for a 10K too.", artwork: .symbol("point.3.connected.trianglepath.dotted"),
                destination: .today, createdAt: now.addingTimeInterval(-5 * 3600)
            ),
            InItNotification(
                id: "sample-achievement", kind: .achievement, title: "Seven days. No small thing.",
                body: "You kept a commitment every day this week.", artwork: .milo(.cheering),
                destination: .achievements, createdAt: now.addingTimeInterval(-26 * 3600), readAt: now.addingTimeInterval(-25 * 3600)
            ),
            InItNotification(
                id: "sample-focus", kind: .focusComplete, title: "That's 25 minutes well spent.",
                body: "Session complete. Nicely done.", artwork: .milo(.cheering), destination: .focus,
                createdAt: now.addingTimeInterval(-30 * 3600), readAt: now.addingTimeInterval(-29 * 3600)
            ),
        ]
        for sample in samples {
            book.record(sample)
        }
        return book
    }
}

/// ⚠️ A scripted stand-in for the system's notification permission, for previews and tests.
public actor FixtureSystemNotifications: SystemNotificationControlling {
    public private(set) var status: ReminderAuthorization
    public private(set) var requests = 0
    private let grants: Bool

    public init(status: ReminderAuthorization = .notDetermined, grants: Bool = true) {
        self.status = status
        self.grants = grants
    }

    public func authorization() async -> ReminderAuthorization {
        status
    }

    public func requestAuthorization() async -> ReminderAuthorization {
        requests += 1
        if status == .notDetermined {
            status = grants ? .authorized : .denied
        }
        return status
    }

    public func registerForRemoteNotifications() async {}

    public func currentPushToken() async -> String? {
        nil
    }
}
