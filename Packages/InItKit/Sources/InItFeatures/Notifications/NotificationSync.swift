import Foundation
import InItCore
import OSLog

/// Brings this device and the server into step for the signed-in person: what the server wrote to their history while
/// the app was closed, read marks, and this device's push token. Every step is best effort: offline, nothing changes
/// and the local history still works.
@MainActor
public struct NotificationSync {
    private let dependencies: AppDependencies
    private let logger = Logger(subsystem: "com.initapp.ios", category: "notifications")

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func run() async {
        let user = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        await dependencies.notificationBook.update(for: user) { $0.prune(now: now) }
        guard let remote = dependencies.notificationRemote else { return }
        do {
            let recent = try await remote.recent(viewer: user)
            // Only merge into the account that's still signed in.
            guard dependencies.currentUserID == user else { return }
            await dependencies.notificationBook.update(for: user) { $0.merge(remote: recent) }
            NotificationCenter.default.post(name: .inItNotificationsChanged, object: nil)
        } catch {
            logger.info("Notification history not refreshed (offline or not signed in)")
        }
        await registerDevice()
    }

    /// Gives the server this device's push token, when permission is granted and the system has handed one over. The
    /// server moves a token that belonged to another account on this phone to this one.
    public func registerDevice() async {
        guard let remote = dependencies.notificationRemote, let system = dependencies.systemNotifications,
              await system.authorization() == .authorized else { return }
        await system.registerForRemoteNotifications()
        guard let token = await system.currentPushToken() else { return }
        do {
            try await remote.registerDevice(
                token: token,
                environment: dependencies.buildInfo.isDevelopment ? .sandbox : .production,
                appVersion: dependencies.buildInfo.version,
                viewer: dependencies.currentUserID
            )
        } catch {
            logger.info("Push token not registered yet")
        }
    }

    /// Sends the person's choices to the server, which applies them before any push.
    public func savePreferences(_ preferences: NotificationPreferences) async {
        try? await dependencies.notificationRemote?.savePreferences(
            preferences, timeZone: .current, viewer: dependencies.currentUserID
        )
    }
}
