import InItCore
import InItDesignSystem
import InItNotificationUI
import OSLog
import SwiftUI
import UIKit
import UserNotifications
import UserNotificationsUI

/// What a notification shows when it's pressed and held: `ExpandedNotificationView`, in Matcha, following the phone's
/// light or dark appearance. Everything comes from the notification itself (its text, its payload and the picture the
/// service extension attached); nothing is fetched and no app data is read. The buttons are the system's.
final class NotificationViewController: UIViewController, UNNotificationContentExtension {
    private var host: UIHostingController<AnyView>?
    private let logger = Logger(subsystem: "com.initapp.ios", category: "push-content")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
    }

    func didReceive(_ notification: UNNotification) {
        let content = notification.request.content
        guard let parsed = PushPayload.notification(
            userInfo: content.userInfo, title: content.title, body: content.body, receivedAt: notification.date
        ) else {
            logger.error("Expanded view: payload not readable")
            return
        }
        logger.info("Expanded view for \(parsed.kind.rawValue, privacy: .public)")
        let rich = PushRichContent(userInfo: content.userInfo)
        let category = PushPayload.Category(rawValue: content.categoryIdentifier) ?? PushPayload.Category(kind: parsed.kind)
        let photo = rich.isPrivate ? nil : Self.photo(in: content.attachments)
        show(AnyView(
            ExpandedNotificationView(notification: parsed, category: category, rich: rich, photo: photo.map { Image(uiImage: $0) })
                .theme(.matcha)
        ))
    }

    private func show(_ content: AnyView) {
        if let host {
            host.rootView = content
        } else {
            let host = UIHostingController(rootView: content)
            host.view.backgroundColor = .clear
            host.sizingOptions = [.preferredContentSize]
            addChild(host)
            host.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(host.view)
            // Pinned on every side; the height comes from `preferredContentSize` below.
            NSLayoutConstraint.activate([
                host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                host.view.topAnchor.constraint(equalTo: view.topAnchor),
                host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            host.didMove(toParent: self)
            self.host = host
        }
        let width = view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width
        let height = host?.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height ?? 0
        logger.info("Expanded view size \(Int(width)) x \(Int(height))")
        if height > 0 {
            preferredContentSize = CGSize(width: width, height: ceil(height))
        }
    }

    /// The plain photo the service extension attached (identifier "photo"), if it found one.
    static func photo(in attachments: [UNNotificationAttachment]) -> UIImage? {
        guard let attachment = attachments.first(where: { $0.identifier == "photo" }) else { return nil }
        let url = attachment.url
        guard url.startAccessingSecurityScopedResource() else { return nil }
        defer { url.stopAccessingSecurityScopedResource() }
        return (try? Data(contentsOf: url)).flatMap(UIImage.init(data:))
    }
}
