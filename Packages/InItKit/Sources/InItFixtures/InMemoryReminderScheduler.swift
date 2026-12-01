import InItCore

/// A local reminder scheduler for previews and tests, with no system permission prompts.
public actor InMemoryReminderScheduler: ReminderScheduling {
    private var activeUser: UserID?
    private var pending: [GoalID: [PlannedReminder]] = [:]
    private var status: ReminderAuthorization

    public init(authorization: ReminderAuthorization = .authorized) {
        status = authorization
    }

    public func authorization() -> ReminderAuthorization {
        status
    }

    public func requestAuthorization() -> ReminderAuthorization {
        if status == .notDetermined {
            status = .authorized
        }
        return status
    }

    public func activate(for userID: UserID?) {
        if activeUser != userID {
            pending.removeAll()
            activeUser = userID
        }
    }

    public func replace(_ reminders: [PlannedReminder], for goalID: GoalID, ownerID: UserID) {
        guard activeUser == ownerID, status == .authorized else { return }
        pending[goalID] = reminders
    }

    public func reminders(for goalID: GoalID) -> [PlannedReminder] {
        pending[goalID] ?? []
    }
}
