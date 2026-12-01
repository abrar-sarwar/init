#if os(iOS)
    import Foundation
    import InItCore
    import OSLog
    import UserNotifications

    /// "Your week is ready" as a repeating local notification. Nothing is scheduled until the person
    /// switches it on, and permission is only asked for at that moment.
    public actor LocalWrappedReadyScheduler: WrappedReadyScheduling {
        private static let prefix = "wrapped-ready|"
        private let center = UNUserNotificationCenter.current()
        private let logger = Logger(subsystem: "com.initapp.ios", category: "wrapped")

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

        public func apply(_ requests: [WrappedReadyRequest], for user: UserID) async {
            let accountPrefix = Self.prefix + "\(user)|"
            let pending = await center.pendingNotificationRequests()
            // Clears this account's and any other account's leftovers: only one account's are ever pending.
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(Self.prefix) })
            guard !requests.isEmpty, await authorization() == .authorized else { return }
            for request in requests {
                let content = UNMutableNotificationContent()
                content.title = request.title
                content.body = request.body
                content.sound = .default
                let notification = UNNotificationRequest(
                    identifier: accountPrefix + request.id,
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: request.components, repeats: true)
                )
                do {
                    try await center.add(notification)
                } catch {
                    logger.error("Couldn't schedule a Wrapped notification")
                }
            }
        }
    }
#endif
