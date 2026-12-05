import Foundation
import InItCore

/// Connects the system's notification callbacks (which arrive in the app delegate, outside any screen) to the app's
/// presenter and router. There is one app, so there is one bridge.
///
/// - A notification arriving while the app is open and signed in is handed to the in-app presenter, and the system's
///   own banner is not shown, so nothing appears twice.
/// - A tap on a notification, including one that launched the app from cold, is kept until the shell is ready and then
///   routed once.
/// - The presenter is held weakly and belongs to one account: after an account switch, the previous one's is gone and a
///   notification for the wrong account is never shown.
@MainActor
public final class NotificationEventBridge {
    public static let shared = NotificationEventBridge()

    private weak var presenter: InAppNotificationPresenter?
    private var attachedUser: UserID?
    private var route: ((NotificationDestination) -> Void)?
    /// A tap that arrived before the shell could route it (a cold start, or during sign-in).
    public private(set) var pendingDestination: NotificationDestination?
    /// An action pressed on a notification before the shell was up (it opens the app, then runs once).
    private var pendingAction: (NotificationAction, InItNotification)?

    public init() {}

    public func attach(
        _ presenter: InAppNotificationPresenter, userID: UserID, route: @escaping @MainActor (NotificationDestination) -> Void
    ) {
        self.presenter = presenter
        attachedUser = userID
        self.route = route
        if let (action, notification) = pendingAction {
            pendingAction = nil
            Task { await presenter.perform(action, on: notification) }
        } else if let pending = pendingDestination {
            pendingDestination = nil
            route(pending)
        }
    }

    public func detach(_ presenter: InAppNotificationPresenter) {
        guard self.presenter === presenter else { return }
        self.presenter = nil
        attachedUser = nil
        route = nil
    }

    /// Whether the app can show it itself. When `false`, the system shows its own banner.
    public var canPresentInApp: Bool {
        presenter != nil
    }

    /// A notification arrived while the app is in front. Returns `false` when there's nobody signed in to show it to.
    @discardableResult
    public func presentInApp(_ notification: InItNotification) async -> Bool {
        guard let presenter else { return false }
        // Addressed to another account (the phone switched after it was sent): shown nowhere, stored nowhere.
        if let recipient = notification.recipientID, recipient != attachedUser {
            return true
        }
        await presenter.post(notification)
        return true
    }

    /// The person tapped a notification (or one of its actions) on the lock screen or in Notification Center.
    public func open(_ destination: NotificationDestination) {
        if let route {
            route(destination)
        } else {
            pendingDestination = destination
        }
    }

    /// An action button on a system notification.
    public func perform(_ action: NotificationAction, on notification: InItNotification) async {
        guard let presenter else {
            pendingAction = (action, notification)
            return
        }
        await presenter.perform(action, on: notification)
    }

    /// "Reply" typed under a message notification. Sent only by the account the message was for, and only while the
    /// app is running (it usually is, in the background); otherwise nothing is sent and `false` comes back, so the caller
    /// can say so rather than send it hours later.
    public func reply(_ text: String, to notification: InItNotification) async -> Bool {
        var waited = 0
        while presenter == nil, waited < 30 {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
        guard let presenter else { return false }
        return await presenter.reply(text, to: notification)
    }

    /// A Level 1 confirmation from anywhere in the app. Quietly does nothing when the shell isn't up.
    public func confirm(_ feedback: MicroFeedback) {
        presenter?.confirm(feedback)
    }

    /// Who the attached presenter belongs to. Actions also check the push's recipient against it (`perform`, `reply`).
    var currentUser: UserID? {
        attachedUser
    }
}

public extension Notification.Name {
    /// The system handed the app a new push token.
    static let inItPushTokenChanged = Notification.Name("InIt.pushTokenChanged")
}
