import Foundation

/// The system side of notifications on this device: permission, and registering for pushes. Permission is only ever
/// asked for from something the person did (turning notifications on, adding a reminder, starting a focus session),
/// never at launch.
public protocol SystemNotificationControlling: Sendable {
    func authorization() async -> ReminderAuthorization
    func requestAuthorization() async -> ReminderAuthorization
    /// Asks the system for a push token when permission is granted. The token arrives through the app delegate.
    func registerForRemoteNotifications() async
    /// The current push token, once the system has given one.
    func currentPushToken() async -> String?
}
