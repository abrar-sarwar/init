#if canImport(UIKit)
    import Foundation
    import InItCore
    import Intents
    import UIKit
    import UserNotifications

    /// What the notification service extension does to a push before it's shown, in one place so the app's developer
    /// tools can run exactly the same code on a simulator (where simulated pushes skip service extensions):
    ///
    /// 1. The picture: the person's or circle's photo when the push links one (HTTPS, size and time limits), otherwise
    ///    InIt's own art for the kind. Attached as "art" (the thumbnail) and, if there is a photo, "photo" (for the
    ///    expanded view to frame).
    /// 2. Messages become communication notifications with the sender's picture, where the app is entitled to them.
    ///
    /// Private previews get only InIt's art. Anything that fails leaves the text as it came.
    public enum NotificationEnricher {
        public static func enrich(_ incoming: UNNotificationContent, session: URLSession = .shared) async -> UNNotificationContent {
            guard let content = incoming.mutableCopy() as? UNMutableNotificationContent,
                  let notification = PushPayload.notification(
                      userInfo: content.userInfo, title: content.title, body: content.body, receivedAt: Date()
                  )
            else { return incoming }
            let rich = PushRichContent(userInfo: content.userInfo)
            if content.categoryIdentifier.isEmpty {
                content.categoryIdentifier = PushPayload.Category(kind: notification.kind).rawValue
            }

            var photo: UIImage?
            if let url = NotificationAttachmentMaker.photoURL(for: notification, rich: rich) {
                photo = await NotificationAttachmentMaker.loadPhoto(from: url, session: session)
            }
            guard !Task.isCancelled else { return incoming }

            let art = await MainActor.run { NotificationAttachmentMaker.pngData(for: notification, rich: rich, photo: photo) }
            var attachments: [UNNotificationAttachment] = []
            if let art, let attachment = NotificationAttachmentMaker.attachment(pngData: art, identifier: "art") {
                attachments.append(attachment)
            }
            if let photoData = photo?.pngData(),
               let attachment = NotificationAttachmentMaker.attachment(pngData: photoData, identifier: "photo") {
                attachments.append(attachment)
            }
            content.attachments = attachments
            NotificationAttachmentMaker.logger.info(
                "Picture for \(notification.kind.rawValue, privacy: .public): art \(art != nil), photo \(photo != nil), attached \(attachments.count)"
            )

            return await communicationContent(content, notification: notification, rich: rich, art: art) ?? content
        }

        /// A message shown as a communication notification: the sender's picture in place of the app icon. Needs the
        /// Communication Notifications capability (docs/NOTIFICATIONS.md); without it the system keeps the ordinary style.
        static func communicationContent(
            _ content: UNMutableNotificationContent, notification: InItNotification, rich: PushRichContent, art: Data?
        ) async -> UNNotificationContent? {
            guard [.directMessage, .circleMessage].contains(notification.kind), !rich.isPrivate,
                  let name = rich.actorName, let actor = notification.actorID
            else { return nil }
            let handle = INPersonHandle(value: actor.rawValue.uuidString, type: .unknown)
            let sender = INPerson(
                personHandle: handle, nameComponents: nil, displayName: name, image: art.map { INImage(imageData: $0) },
                contactIdentifier: nil, customIdentifier: actor.rawValue.uuidString
            )
            let group = notification.kind == .circleMessage ? rich.circleName.map { INSpeakableString(spokenPhrase: $0) } : nil
            let intent = INSendMessageIntent(
                recipients: nil, outgoingMessageType: .outgoingMessageText, content: nil, speakableGroupName: group,
                conversationIdentifier: content.threadIdentifier, serviceName: nil, sender: sender, attachments: nil
            )
            let interaction = INInteraction(intent: intent, response: nil)
            interaction.direction = .incoming
            try? await interaction.donate()
            return try? content.updating(from: intent)
        }
    }
#endif
