#if os(iOS)
    import Foundation
    import InItCore
    import InItFeatures
    import Intents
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

        private static let logger = Logger(subsystem: "com.initapp.ios", category: "push")
        private var logger: Logger {
            Self.logger
        }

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

        /// One category per `PushPayload.Category`, with the buttons it lists. Text shown when previews are hidden says
        /// what it is without saying who.
        static var categories: Set<UNNotificationCategory> {
            Set(PushPayload.Category.allCases.map { category in
                UNNotificationCategory(
                    identifier: category.rawValue,
                    actions: category.actions.map(systemAction),
                    intentIdentifiers: category == .message ? [INSendMessageIntentIdentifier] : [],
                    hiddenPreviewsBodyPlaceholder: hiddenPlaceholder(category),
                    options: []
                )
            })
        }

        static func systemAction(_ action: NotificationAction) -> UNNotificationAction {
            let id = action.rawValue
            switch action {
            case .reply:
                // Sent from the background, as the person signed in (NotificationEventBridge.reply).
                return UNTextInputNotificationAction(
                    identifier: id, title: action.title, options: [],
                    icon: UNNotificationActionIcon(systemImageName: "arrowshape.turn.up.left"),
                    textInputButtonTitle: "Send", textInputPlaceholder: "Message"
                )
            case .later:
                return UNNotificationAction(
                    identifier: id, title: action.title, options: [], icon: UNNotificationActionIcon(systemImageName: "clock")
                )
            case .acceptFriend:
                return UNNotificationAction(
                    identifier: id, title: action.title, options: [.foreground],
                    icon: UNNotificationActionIcon(systemImageName: "person.badge.plus")
                )
            case .declineFriend:
                return UNNotificationAction(identifier: id, title: action.title, options: [.foreground])
            case .joinCircle:
                // Opens the join screen: what's shared is chosen there.
                return UNNotificationAction(
                    identifier: id, title: action.title, options: [.foreground],
                    icon: UNNotificationActionIcon(systemImageName: "person.2")
                )
            case .cheer:
                return UNNotificationAction(
                    identifier: id, title: action.title, options: [.foreground],
                    icon: UNNotificationActionIcon(systemImageName: "hands.clap")
                )
            case .view:
                return UNNotificationAction(identifier: id, title: action.title, options: [.foreground])
            }
        }

        static func hiddenPlaceholder(_ category: PushPayload.Category) -> String {
            switch category {
            case .friendRequest: "A friend request"
            case .circleInvite: "An invitation"
            case .message: "A message"
            case .progress: "News from your people"
            case .achievement: "Something you earned"
            case .reminder: "A reminder"
            case .general: "Something new in InIt"
            }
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

        /// The response is read here, synchronously; the work runs afterwards and the system's completion is called on the
        /// main thread, which UIKit requires (it updates the app's snapshot; the app crashed when it ran elsewhere).
        public func userNotificationCenter(
            _: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
            withCompletionHandler completionHandler: @escaping @Sendable () -> Void
        ) {
            let content = response.notification.request.content
            let parsed = PushPayload.notification(
                userInfo: content.userInfo, title: content.title, body: content.body,
                receivedAt: response.notification.date
            )
            let action = NotificationAction(rawValue: response.actionIdentifier)
            let typed = (response as? UNTextInputNotificationResponse)?.userText ?? ""
            let later = action == .later ? Self.snoozeRequest(for: response.notification.request) : nil
            logger.info("Notification response: \(action?.rawValue ?? "open", privacy: .public)")
            Task { @MainActor in
                await Self.respond(to: parsed, action: action, typed: typed, later: later)
                completionHandler()
            }
        }

        private static func respond(
            to parsed: InItNotification?, action: NotificationAction?, typed: String, later: SendableRequest?
        ) async {
            switch (parsed, action) {
            case let (parsed?, .reply?):
                if await !NotificationEventBridge.shared.reply(typed, to: parsed) {
                    await notifyReplyNotSent(for: parsed)
                }
            case (_, .later?):
                if let later {
                    await snooze(later)
                }
            case let (parsed?, action?):
                await NotificationEventBridge.shared.perform(action, on: parsed)
            default:
                if let destination = parsed?.destination {
                    await NotificationEventBridge.shared.open(destination)
                }
            }
        }

        /// A request made on the delegate's thread and only handed to the notification center afterwards.
        struct SendableRequest: @unchecked Sendable {
            let value: UNNotificationRequest
        }

        /// "In an hour": the same reminder, once more, an hour from now.
        static func snoozeRequest(for request: UNNotificationRequest) -> SendableRequest? {
            guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else { return nil }
            return SendableRequest(value: UNNotificationRequest(
                identifier: request.identifier + "|later",
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false)
            ))
        }

        private static func snooze(_ request: SendableRequest) async {
            do {
                try await UNUserNotificationCenter.current().add(request.value)
                logger.info("Reminder moved an hour later")
            } catch {
                logger.error("Couldn't move a reminder to later")
            }
        }

        /// Says so when a typed reply couldn't be sent, instead of sending it whenever the app is next opened.
        private static func notifyReplyNotSent(for message: InItNotification) async {
            let content = UNMutableNotificationContent()
            content.title = "Your reply didn't send"
            content.body = "Open the conversation to try again."
            content.categoryIdentifier = PushPayload.Category.general.rawValue
            content.threadIdentifier = "reply-failed"
            content.userInfo = PushPayload.userInfo(for: InItNotification(
                kind: .directMessage, title: content.title, body: content.body, artwork: .symbol("bubble.left"),
                destination: message.kind == .circleMessage ? message.circleID.map { .circle($0) } : .messages,
                createdAt: Date(), dedupeKey: "reply-failed|" + message.id, recipientID: message.recipientID
            ))
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: "reply-failed|" + message.id, content: content, trigger: nil)
            )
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
