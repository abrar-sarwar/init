#if os(iOS)
    import Foundation
    import InItCore
    import UserNotifications

    /// Break and session-end alerts for a focus session, delivered by the system even if the app is closed. Permission is
    /// requested the first time someone starts a session (their own action), never at launch, and declining just means no alerts.
    public struct LocalFocusNotifier: FocusNotifying {
        private static let prefix = "focus|"

        public init() {}

        public func schedule(_ notifications: [FocusNotification]) async {
            let center = UNUserNotificationCenter.current()
            var status = await center.notificationSettings().authorizationStatus
            if status == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
                status = await center.notificationSettings().authorizationStatus
            }
            guard status == .authorized || status == .provisional || status == .ephemeral else { return }
            for item in notifications {
                let delay = item.at.timeIntervalSinceNow
                guard delay > 1 else { continue }
                let content = UNMutableNotificationContent()
                content.title = item.title
                content.body = item.body
                content.sound = .default
                content.interruptionLevel = .timeSensitive
                content.userInfo = PushPayload.userInfo(for: InItNotification(
                    id: Self.prefix + item.id, kind: .focusComplete, title: item.title, body: item.body,
                    artwork: .milo(.cheering), destination: .focus, createdAt: item.at, dedupeKey: Self.prefix + item.id
                ))
                content.threadIdentifier = "focus"
                content.categoryIdentifier = PushPayload.Category.reminder.rawValue
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: Self.prefix + item.id, content: content, trigger: trigger))
            }
        }

        public func cancelAll() async {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
            center.removePendingNotificationRequests(withIdentifiers: pending)
        }
    }
#endif
