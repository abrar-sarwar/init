#if os(iOS)
    import Foundation
    import InItCore
    import OSLog
    import UserNotifications

    /// Account-scoped pending notifications on this device.
    public actor LocalGoalReminderScheduler: ReminderScheduling {
        private static let prefix = "goal-reminder|"
        private let center = UNUserNotificationCenter.current()
        private let gate = SerialGate()
        private let logger = Logger(subsystem: "com.initapp.ios", category: "reminders")
        private var activeUser: UserID?

        public init() {}

        public func authorization() async -> ReminderAuthorization {
            switch await center.notificationSettings().authorizationStatus {
            case .notDetermined: .notDetermined
            case .denied: .denied
            case .authorized, .provisional, .ephemeral: .authorized
            @unknown default: .unavailable
            }
        }

        public func requestAuthorization() async -> ReminderAuthorization {
            do {
                _ = try await center.requestAuthorization(options: [.alert, .sound])
            } catch {
                logger.error("Couldn't ask for notification authorization")
            }
            return await authorization()
        }

        public func activate(for userID: UserID?) async {
            await gate.run { await self.activateAccount(userID) }
        }

        public func replace(_ reminders: [PlannedReminder], for goalID: GoalID, ownerID: UserID) async {
            await gate.run { await self.replacePending(reminders, for: goalID, ownerID: ownerID) }
        }

        public func announce(_ announcement: CompletionAnnouncement, ownerID: UserID) async {
            await gate.run { await self.deliver(announcement, ownerID: ownerID) }
        }

        /// Delivered now. The identifier is the completion's own, so the same completion announced again
        /// (another load, a retry) replaces the first instead of adding a second.
        private func deliver(_ announcement: CompletionAnnouncement, ownerID: UserID) async {
            guard activeUser == ownerID, await authorization() == .authorized else { return }
            let identifier = "goal-completion|\(ownerID)|\(announcement.id)"
            let delivered = await center.deliveredNotifications().map(\.request.identifier)
            guard !delivered.contains(identifier) else { return }
            let content = UNMutableNotificationContent()
            content.title = announcement.title
            content.body = announcement.body
            content.sound = .default
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
            } catch {
                logger.error("Couldn't deliver a completion notification")
            }
        }

        private func activateAccount(_ userID: UserID?) async {
            activeUser = userID
            let accountPrefix = userID.map { Self.prefix + "\($0)|" }
            let requests = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: requests.map(\.identifier).filter { id in
                id.hasPrefix(Self.prefix) && !(accountPrefix.map { id.hasPrefix($0) } ?? false)
            })
        }

        private func replacePending(_ reminders: [PlannedReminder], for goalID: GoalID, ownerID: UserID) async {
            guard activeUser == ownerID else { return }
            let prefix = Self.prefix + "\(ownerID)|\(goalID)|"
            let requests = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: requests.map(\.identifier).filter { $0.hasPrefix(prefix) })
            guard await authorization() == .authorized else { return }
            for reminder in reminders {
                let delay = reminder.fireDate.timeIntervalSinceNow
                guard delay > 0 else { continue }
                let content = UNMutableNotificationContent()
                content.title = reminder.title
                content.body = reminder.body
                content.sound = .default
                // The same payload a push carries: a tap opens the goal, and in the foreground it shows in-app.
                // Progress (when the goal isn't private) and who it's for travel with it, for the expanded view.
                content.userInfo = PushPayload.userInfo(
                    for: InItNotification(
                        id: reminder.id, kind: .goalReminder, title: reminder.title, body: reminder.body,
                        artwork: .milo(.happy), destination: .goal(goalID), createdAt: reminder.fireDate,
                        dedupeKey: reminder.id
                    ),
                    rich: PushRichContent(recipient: ownerID, progress: reminder.progress, miloMood: .happy)
                )
                content.threadIdentifier = "goals|\(goalID)"
                content.categoryIdentifier = PushPayload.Category.reminder.rawValue
                let request = UNNotificationRequest(
                    identifier: prefix + reminder.id,
                    content: content,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                )
                do {
                    try await center.add(request)
                } catch {
                    logger.error("Couldn't schedule a goal reminder")
                }
            }
        }
    }
#endif
