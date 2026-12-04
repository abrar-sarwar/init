#if os(iOS)
    import Foundation
    import InItCore
    import InItFeatures
    import OSLog
    import UIKit
    import UserNotifications

    /// The app's link to the system's notifications: permission, the push token, the action buttons, and what happens
    /// when one arrives or is tapped.
    ///
    /// - Arriving while InIt is open and signed in: shown by the in-app presenter, and the system banner is suppressed,
    ///   so it never appears twice. Signed out (or before the shell is up), the system shows it as usual.
    /// - Tapped, or an action pressed (even one that launched the app from cold): routed through the bridge, which keeps
    ///   it until the shell can open it.
    public final class PushNotificationController: NSObject, SystemNotificationControlling, UNUserNotificationCenterDelegate,
        @unchecked Sendable {
        public static let shared = PushNotificationController()

        private let logger = Logger(subsystem: "com.initapp.ios", category: "push")
        private let lock = NSLock()
        private var token: String?

        override private init() {
            super.init()
        }

        /// Call at launch, before the first notification can be delivered: a cold-start tap is only reported to a
        /// delegate that's already set.
        @MainActor
        public func install() {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.setNotificationCategories(Self.categories)
        }

        static var categories: Set<UNNotificationCategory> {
            let accept = UNNotificationAction(identifier: NotificationAction.acceptFriend.rawValue, title: "Accept", options: [.foreground])
            let decline = UNNotificationAction(
                identifier: NotificationAction.declineFriend.rawValue, title: "Not now", options: [.foreground, .destructive]
            )
            let view = UNNotificationAction(identifier: NotificationAction.view.rawValue, title: "View", options: [.foreground])
            return [
                UNNotificationCategory(
                    identifier: PushPayload.Category.friendRequest.rawValue, actions: [accept, decline], intentIdentifiers: [],
                    hiddenPreviewsBodyPlaceholder: "Someone wants to lock in with you", options: []
                ),
                UNNotificationCategory(
                    identifier: PushPayload.Category.circleInvite.rawValue, actions: [view], intentIdentifiers: [],
                    hiddenPreviewsBodyPlaceholder: "An invitation", options: []
                ),
                UNNotificationCategory(
                    identifier: PushPayload.Category.general.rawValue, actions: [], intentIdentifiers: [],
                    hiddenPreviewsBodyPlaceholder: "Something new in InIt", options: []
                ),
            ]
        }

        // MARK: SystemNotificationControlling

        public func authorization() async -> ReminderAuthorization {
            switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
            case .notDetermined: .notDetermined
            case .denied: .denied
            case .authorized, .provisional, .ephemeral: .authorized
            @unknown default: .unavailable
            }
        }

        public func requestAuthorization() async -> ReminderAuthorization {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                logger.error("Couldn't ask for notification permission")
            }
            return await authorization()
        }

        public func registerForRemoteNotifications() async {
            await MainActor.run { UIApplication.shared.registerForRemoteNotifications() }
        }

        public func currentPushToken() async -> String? {
            lock.withLock { token }
        }

        // MARK: Token (from the app delegate)

        func didRegister(deviceToken: Data) {
            let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
            lock.withLock { token = hex }
            logger.info("Received a push token")
            NotificationCenter.default.post(name: .inItPushTokenChanged, object: nil)
        }

        func didFailToRegister(_ error: any Error) {
            // Expected without the Push Notifications capability (see docs/NOTIFICATIONS.md) and on some simulators.
            logger.info("No push token: \(error.localizedDescription, privacy: .public)")
        }

        // MARK: UNUserNotificationCenterDelegate

        public func userNotificationCenter(
            _: UNUserNotificationCenter, willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions {
            let content = notification.request.content
            guard let parsed = PushPayload.notification(
                userInfo: content.userInfo, title: content.title, body: content.body, receivedAt: notification.date
            ) else {
                // Not one of ours (or an older local reminder without a payload): let the system show it.
                return [.banner, .list, .sound]
            }
            let shownInApp = await NotificationEventBridge.shared.presentInApp(parsed)
            return shownInApp ? [] : [.banner, .list, .sound]
        }

        public func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
            let content = response.notification.request.content
            let parsed = PushPayload.notification(
                userInfo: content.userInfo, title: content.title, body: content.body,
                receivedAt: response.notification.date
            )
            let identifier = response.actionIdentifier
            if let parsed, let action = NotificationAction(rawValue: identifier) {
                await NotificationEventBridge.shared.perform(action, on: parsed)
            } else if let destination = parsed?.destination {
                await NotificationEventBridge.shared.open(destination)
            }
        }
    }

    /// The app delegate: sets the notification delegate at launch and hands the push token over.
    public final class InItAppDelegate: NSObject, UIApplicationDelegate {
        public func application(
            _: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil
        ) -> Bool {
            PushNotificationController.shared.install()
            return true
        }

        public func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
            PushNotificationController.shared.didRegister(deviceToken: deviceToken)
        }

        public func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
            PushNotificationController.shared.didFailToRegister(error)
        }
    }
#endif
