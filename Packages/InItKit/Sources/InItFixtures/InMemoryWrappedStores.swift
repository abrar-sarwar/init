import Foundation
import InItCore

/// In-memory Wrapped preferences for previews and tests.
public actor InMemoryWrappedPreferencesStore: WrappedPreferencesStoring {
    private var stored: [UserID: WrappedPreferences]

    public init(stored: [UserID: WrappedPreferences] = [:]) {
        self.stored = stored
    }

    public func preferences(for user: UserID) async -> WrappedPreferences {
        stored[user] ?? .standard
    }

    public func save(_ preferences: WrappedPreferences, for user: UserID) async {
        stored[user] = preferences
    }
}

/// Records what would be scheduled, for tests and previews. Nothing is delivered.
public actor InMemoryWrappedReadyScheduler: WrappedReadyScheduling {
    public private(set) var applied: [UserID: [WrappedReadyRequest]] = [:]
    private var status: ReminderAuthorization

    public init(authorization: ReminderAuthorization = .authorized) {
        status = authorization
    }

    public func authorization() async -> ReminderAuthorization {
        status
    }

    public func requestAuthorization() async -> ReminderAuthorization {
        if status == .notDetermined {
            status = .authorized
        }
        return status
    }

    public func apply(_ requests: [WrappedReadyRequest], for user: UserID) async {
        applied[user] = requests
    }
}
