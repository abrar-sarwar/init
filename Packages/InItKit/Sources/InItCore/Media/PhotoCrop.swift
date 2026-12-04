import Foundation

/// Where a picture of a given shape is cut from a source photo. Pure geometry so it can be tested.
///
/// `aspect` is the window's width divided by its height (1 for a round avatar, wider for a banner).
/// `zoom` 1 shows the largest centred window of that shape; larger values zoom in. `offsetX`/`offsetY`
/// are how far the photo has been dragged, as a fraction of the window's width and height (right/down
/// positive). `CircleCrop` is the square case.
public struct PhotoCrop: Sendable, Hashable {
    /// A rectangle of the source photo, in pixels.
    public struct Rect: Sendable, Hashable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    public static let maxZoom: Double = 5

    public let aspect: Double
    public var zoom: Double
    public var offsetX: Double
    public var offsetY: Double

    public init(aspect: Double = 1, zoom: Double = 1, offsetX: Double = 0, offsetY: Double = 0) {
        self.aspect = aspect > 0 && aspect.isFinite ? aspect : 1
        self.zoom = min(max(zoom.isFinite ? zoom : 1, 1), Self.maxZoom)
        self.offsetX = offsetX.isFinite ? offsetX : 0
        self.offsetY = offsetY.isFinite ? offsetY : 0
    }

    /// The window's size in source pixels: the largest of this shape that fits, divided by the zoom.
    public func windowSize(imageWidth: Double, imageHeight: Double) -> (width: Double, height: Double) {
        guard imageWidth > 0, imageHeight > 0 else { return (0, 0) }
        let fitted: (Double, Double) = imageWidth / imageHeight > aspect
            ? (imageHeight * aspect, imageHeight)
            : (imageWidth, imageWidth / aspect)
        return (fitted.0 / zoom, fitted.1 / zoom)
    }

    /// The largest drag that still keeps the photo covering the whole window.
    public func maxOffset(imageWidth: Double, imageHeight: Double) -> (x: Double, y: Double) {
        let window = windowSize(imageWidth: imageWidth, imageHeight: imageHeight)
        guard window.width > 0, window.height > 0 else { return (0, 0) }
        return (
            max(0, (imageWidth - window.width) / 2 / window.width),
            max(0, (imageHeight - window.height) / 2 / window.height)
        )
    }

    /// The same crop with the drag kept inside the photo.
    public func clamped(imageWidth: Double, imageHeight: Double) -> PhotoCrop {
        let limit = maxOffset(imageWidth: imageWidth, imageHeight: imageHeight)
        return PhotoCrop(
            aspect: aspect,
            zoom: zoom,
            offsetX: min(max(offsetX, -limit.x), limit.x),
            offsetY: min(max(offsetY, -limit.y), limit.y)
        )
    }

    /// The part of the source photo, in pixels, that the picture is made from. Always inside the photo.
    public func sourceRect(imageWidth: Double, imageHeight: Double) -> Rect {
        let window = windowSize(imageWidth: imageWidth, imageHeight: imageHeight)
        let c = clamped(imageWidth: imageWidth, imageHeight: imageHeight)
        let centerX = imageWidth / 2 - c.offsetX * window.width
        let centerY = imageHeight / 2 - c.offsetY * window.height
        return Rect(x: centerX - window.width / 2, y: centerY - window.height / 2, width: window.width, height: window.height)
    }

    /// Zoomed to `value`, with the drag kept inside the photo.
    public func zoomed(to value: Double, imageWidth: Double, imageHeight: Double) -> PhotoCrop {
        PhotoCrop(aspect: aspect, zoom: value, offsetX: offsetX, offsetY: offsetY)
            .clamped(imageWidth: imageWidth, imageHeight: imageHeight)
    }

    /// Moved by a drag measured in window fractions, with the drag kept inside the photo.
    public func moved(byX dx: Double, y dy: Double, imageWidth: Double, imageHeight: Double) -> PhotoCrop {
        PhotoCrop(aspect: aspect, zoom: zoom, offsetX: offsetX + dx, offsetY: offsetY + dy)
            .clamped(imageWidth: imageWidth, imageHeight: imageHeight)
    }
}

/// The shape and size a person's own pictures are stored at. One place, so the crop window, the
/// stored file and every screen that shows it agree.
public struct ProfileImageFormat: Sendable, Hashable {
    /// Width divided by height.
    public let aspect: Double
    public let pixelWidth: Int
    public let pixelHeight: Int
    /// What the encoder aims for; quality is lowered step by step until the file is at most this big.
    public let targetBytes: Int
    /// Round (avatar) or a rounded rectangle (banner).
    public let isRound: Bool

    /// Square, shown in a circle everywhere.
    public static let avatar = ProfileImageFormat(aspect: 1, pixelWidth: 512, pixelHeight: 512, targetBytes: 300 * 1024, isRound: true)
    /// 5 : 2. Profile banners are drawn 150 points tall across the screen (about 2.2 to 2.6 : 1 on iPhones),
    /// so this keeps the stored picture close to what is shown, with little trimmed at the sides.
    public static let banner = ProfileImageFormat(aspect: 2.5, pixelWidth: 1500, pixelHeight: 600, targetBytes: 500 * 1024, isRound: false)

    /// The format for a profile picture kind, or `nil` for kinds that are not a person's own pictures.
    public static func forKind(_ kind: MediaKind) -> ProfileImageFormat? {
        switch kind {
        case .avatar: .avatar
        case .banner: .banner
        default: nil
        }
    }

    public var identityCrop: PhotoCrop {
        PhotoCrop(aspect: aspect)
    }
}

/// Files the app keeps in its own media folder are referred to by absolute file URLs. iOS may move the app's
/// data container when the app is updated or restored, which breaks those URLs although the file is still there.
public enum MediaLocation {
    /// `url` pointed back into `mediaDirectory` when it names a file in a folder with the same name (an older
    /// container path), else `url` unchanged. Remote URLs and files elsewhere are never touched.
    public static func rebased(_ url: URL?, into mediaDirectory: URL) -> URL? {
        guard let url, url.isFileURL else { return url }
        // Only a plain file name directly in a folder is moved: never `..`, `.` or an empty component anywhere.
        let components = url.path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard !components.isEmpty, !components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return url }
        let folder = url.deletingLastPathComponent()
        guard folder.lastPathComponent == mediaDirectory.lastPathComponent,
              folder.standardizedFileURL.path != mediaDirectory.standardizedFileURL.path else { return url }
        return mediaDirectory.appendingPathComponent(url.lastPathComponent)
    }
}

/// The owner's own photo and banner as chosen on this device, for a profile that syncs. Until pictures have a storage
/// bucket (ADR 0036), a picture is a file on this device: it never leaves it, so the server holds no picture and this
/// copy shows it to its owner.
public struct LocalProfilePictures: Sendable, Hashable, Codable {
    public var avatarURL: URL?
    public var bannerURL: URL?

    public init(avatarURL: URL? = nil, bannerURL: URL? = nil) {
        self.avatarURL = avatarURL
        self.bannerURL = bannerURL
    }

    /// Whether a picture URL can be shown to other people: only an https URL. A file URL names a file on one device.
    public static func isShareable(_ url: URL?) -> Bool {
        url?.scheme?.lowercased() == "https"
    }

    /// What may be sent to the server for a picture: an https URL as it is, anything else as no picture.
    public static func outgoing(_ url: URL?) -> URL? {
        isShareable(url) ? url : nil
    }

    /// The picture to show the owner: the device's copy while the server holds no picture (it never holds a file
    /// URL), otherwise the server's (a picture set on another device wins).
    public static func restored(local: URL?, published: URL?) -> URL? {
        guard published == nil, let local, !isShareable(local) else { return published }
        return local
    }
}
