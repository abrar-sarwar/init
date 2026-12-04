#if canImport(UIKit)
    import Foundation
    import InItCore
    import InItDesignSystem
    import OSLog
    import SwiftUI
    import UIKit
    import UserNotifications

    /// Makes the picture a push carries outside the app. Used by the notification service extension, so it has to be
    /// quick, small and never fail loudly: a remote photo is tried only over HTTPS, with a short timeout and a size limit,
    /// and anything that goes wrong (offline, slow, not an image, too big) falls back to InIt's own art for that kind.
    public enum NotificationAttachmentMaker {
        static let logger = Logger(subsystem: "com.initapp.ios", category: "push-art")
        public static let maximumBytes = 3 * 1024 * 1024
        public static let timeout: TimeInterval = 6
        /// Pixel size of a downloaded photo after it's scaled down.
        static let photoSide: CGFloat = 300

        /// The photo worth fetching for this notification, if any. Never when previews are private.
        public static func photoURL(for notification: InItNotification, rich: PushRichContent) -> URL? {
            guard !rich.isPrivate else { return nil }
            switch notification.artwork {
            case let .person(_, url): return url
            case .circle: return rich.circleImage
            default: return nil
            }
        }

        /// Downloads and checks a photo. `nil` on any failure; the caller draws art instead.
        public static func loadPhoto(from url: URL, session: URLSession = .shared) async -> UIImage? {
            guard url.scheme?.lowercased() == "https" else { return nil }
            var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: timeout)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode),
                      http.mimeType?.hasPrefix("image/") ?? false, data.count <= maximumBytes,
                      let image = UIImage(data: data)
                else {
                    logger.info("Notification photo unusable; drawing art instead")
                    return nil
                }
                return downscaled(image)
            } catch {
                logger.info("Notification photo not loaded; drawing art instead")
                return nil
            }
        }

        static func downscaled(_ image: UIImage) -> UIImage {
            let side = min(image.size.width, image.size.height)
            guard side > photoSide else { return image }
            let scale = photoSide / side
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        }

        /// The picture as PNG: the photo framed the way the app frames it, or the art for the kind. Dark Matcha, the app's
        /// default look.
        @MainActor
        public static func pngData(
            for notification: InItNotification, rich: PushRichContent, photo: UIImage?, side: CGFloat = 120
        ) -> Data? {
            let view = NotificationArtView(
                kind: notification.kind, artwork: notification.artwork, rich: rich,
                photo: photo.map { Image(uiImage: $0) }, size: side, animated: false, loadsRemote: false
            )
            .padding(side * 0.08)
            .frame(width: side * 1.16, height: side * 1.16)
            .environment(\.colors, ResolvedColors(palette: Theme.matcha.palette(isDark: true)))
            .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            renderer.isOpaque = false
            guard let image = renderer.uiImage, let data = image.pngData() else {
                logger.error("Couldn't draw notification art")
                return nil
            }
            return data
        }

        /// Writes the PNG where a notification attachment can be made from it. The system moves the file into its own
        /// store, so it's written to a fresh temporary folder.
        public static func attachment(
            pngData: Data, identifier: String
        ) -> UNNotificationAttachment? {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appending(path: "art.png")
                try pngData.write(to: file)
                return try UNNotificationAttachment(
                    identifier: identifier, url: file,
                    options: [UNNotificationAttachmentOptionsTypeHintKey: "public.png"]
                )
            } catch {
                logger.error("Couldn't attach notification art: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
    }
#endif
