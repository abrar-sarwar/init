import Foundation
import InItCore
import InItNotificationUI
import OSLog
import UIKit
import UserNotifications

/// Runs for a moment when a push arrives (it's marked `mutable-content`), before the system shows it. Adds the picture:
/// the person's profile photo or the circle's photo when the push brings a link to one, otherwise InIt's own art for the
/// kind (initials, the circle's emblem, the achievement's badge, Milo). Messages also become communication
/// notifications with the sender's picture, where the app is entitled to them.
///
/// It never reads the app's data, holds no session and makes no request but the one picture. If anything fails or the
/// system's time runs out, the notification is shown as it came, text intact.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    private let lock = NSLock()
    private var deliver: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?
    private var work: Task<Void, Never>?
    private let logger = Logger(subsystem: "com.initapp.ios", category: "push-service")

    override func didReceive(
        _ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        lock.withLock {
            deliver = contentHandler
            original = request.content
        }
        let content = UncheckedContent(value: request.content)
        work = Task { [weak self] in
            let enriched = await Self.enrich(content.value)
            self?.finish(with: enriched.value)
        }
    }

    override func serviceExtensionTimeWillExpire() {
        logger.info("Out of time; showing the notification without its picture")
        work?.cancel()
        finish(with: lock.withLock { original })
    }

    private func finish(with content: UNNotificationContent?) {
        let handler = lock.withLock {
            defer { deliver = nil }
            return deliver
        }
        guard let handler, let content else { return }
        handler(content)
    }

    struct UncheckedContent: @unchecked Sendable {
        let value: UNNotificationContent
    }

    static func enrich(_ incoming: UNNotificationContent) async -> UncheckedContent {
        await UncheckedContent(value: NotificationEnricher.enrich(incoming))
    }
}
