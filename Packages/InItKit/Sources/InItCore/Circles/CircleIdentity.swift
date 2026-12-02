import Foundation

/// What a circle's picture is made of. Persisted by `rawValue`; never reorder or rename.
public enum CircleIdentityKind: String, Sendable, Codable, CaseIterable {
    /// The InIt pea-pod emblem. What every circle starts with.
    case `default`
    /// An uploaded photo.
    case image
    /// A customised vector emblem.
    case emblem
    /// Initials generated from the circle's name.
    case initials
}

/// A colour in the curated circle palette, referenced by a stable id so the same circle looks the
/// same on every device and every build.
public struct CircleColorOption: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// sRGB hex, `RRGGBB`.
    public let hex: String
}

public struct CirclePatternOption: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
}

public struct CircleEmblemOption: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
}

/// The free, original set of circle artwork. Ids are stable; unknown ids fall back to the pea pod.
public enum CircleEmblemCatalog {
    public static let podID = "pod"

    public static let emblems: [CircleEmblemOption] = [
        .init(id: "pod", name: "Pea pod"),
        .init(id: "sprout", name: "Sprout"),
        .init(id: "leaf", name: "Leaf"),
        .init(id: "mountain", name: "Mountain"),
        .init(id: "book", name: "Book"),
        .init(id: "dumbbell", name: "Dumbbell"),
        .init(id: "bolt", name: "Lightning bolt"),
        .init(id: "star", name: "Star"),
        .init(id: "headphones", name: "Headphones"),
        .init(id: "camera", name: "Camera"),
        .init(id: "controller", name: "Game controller"),
        .init(id: "code", name: "Code"),
    ]

    public static let backgrounds: [CircleColorOption] = [
        .init(id: "forest", name: "Forest", hex: "1F4D36"),
        .init(id: "pea", name: "Pea", hex: "9BCB5B"),
        .init(id: "mint", name: "Mint", hex: "CFE9D2"),
        .init(id: "sky", name: "Sky", hex: "BFDDF2"),
        .init(id: "butter", name: "Butter", hex: "F6E7A6"),
        .init(id: "coral", name: "Coral", hex: "F2B7A5"),
        .init(id: "lavender", name: "Lavender", hex: "D8CDF0"),
        .init(id: "ink", name: "Ink", hex: "26332D"),
    ]

    public static let foregrounds: [CircleColorOption] = [
        .init(id: "cream", name: "Cream", hex: "FBF8EC"),
        .init(id: "pea", name: "Pea", hex: "9BCB5B"),
        .init(id: "forest", name: "Forest", hex: "1F4D36"),
        .init(id: "ink", name: "Ink", hex: "26332D"),
        .init(id: "coral", name: "Coral", hex: "D9694A"),
        .init(id: "sky", name: "Sky", hex: "3F86B8"),
    ]

    public static let patterns: [CirclePatternOption] = [
        .init(id: "none", name: "None"),
        .init(id: "dots", name: "Dots"),
        .init(id: "rings", name: "Rings"),
        .init(id: "rays", name: "Rays"),
        .init(id: "waves", name: "Waves"),
    ]

    public static func emblem(id: String?) -> CircleEmblemOption {
        emblems.first { $0.id == id } ?? emblems[0]
    }

    public static func background(id: String?) -> CircleColorOption {
        backgrounds.first { $0.id == id } ?? backgrounds[0]
    }

    public static func foreground(id: String?) -> CircleColorOption {
        foregrounds.first { $0.id == id } ?? foregrounds[0]
    }
}

/// A circle's picture. The community's identity; not the living pod, which is drawn from members.
public struct CircleIdentity: Sendable, Codable, Hashable {
    public var kind: CircleIdentityKind
    /// Where the uploaded image can be loaded from (file URL locally, signed HTTPS URL remotely).
    public var imageURL: URL?
    /// Stable storage reference, e.g. `<circle id>/<uuid>.jpg` in the `circle-avatars` bucket.
    public var imageStoragePath: String?
    public var emblemID: String?
    public var backgroundColorID: String?
    public var foregroundColorID: String?
    public var patternID: String?
    /// 1–3 characters. `nil` uses the first letters of the circle's name.
    public var initials: String?

    public init(
        kind: CircleIdentityKind = .default,
        imageURL: URL? = nil,
        imageStoragePath: String? = nil,
        emblemID: String? = nil,
        backgroundColorID: String? = nil,
        foregroundColorID: String? = nil,
        patternID: String? = nil,
        initials: String? = nil
    ) {
        self.kind = kind
        self.imageURL = imageURL
        self.imageStoragePath = imageStoragePath
        self.emblemID = emblemID
        self.backgroundColorID = backgroundColorID
        self.foregroundColorID = foregroundColorID
        self.patternID = patternID
        self.initials = initials
    }

    public static let `default` = CircleIdentity()

    public static func image(url: URL, storagePath: String? = nil) -> CircleIdentity {
        CircleIdentity(kind: .image, imageURL: url, imageStoragePath: storagePath)
    }

    /// An image identity with no image behind it is the default, never a blank disc.
    public var normalized: CircleIdentity {
        if kind == .image, imageURL == nil {
            return .default
        }
        return self
    }

    /// Letters to show for an initials picture: the stored ones, else the first letters of the name.
    public func displayInitials(for name: String) -> String {
        let custom = initials?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? Self.initials(from: name) : String(custom.prefix(3)).uppercased()
    }

    public static func initials(from name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace })
            .filter { $0.contains(where: \.isLetter) || $0.contains(where: \.isNumber) }
        let letters = words.prefix(2).compactMap { $0.first(where: { $0.isLetter || $0.isNumber }) }
        let result = String(letters).uppercased()
        return result.isEmpty ? "·" : result
    }
}

public extension Circle {
    /// The picture to draw. Migration rule: circles saved before identities existed show their
    /// uploaded image if they had one, and the pea-pod emblem otherwise. The old emoji is ignored.
    var resolvedIdentity: CircleIdentity {
        if let identity {
            return identity.normalized
        }
        if let avatarURL {
            return .image(url: avatarURL)
        }
        return .default
    }
}

public enum CircleImageError: Error, Sendable, Hashable, LocalizedError {
    case unsupportedType
    case tooLarge(limitBytes: Int)
    case empty

    public var errorDescription: String? {
        switch self {
        case .unsupportedType: "Use a JPEG, PNG or HEIC photo."
        case let .tooLarge(limit): "That picture is too large (limit \(limit / 1024) KB after compression)."
        case .empty: "That picture couldn't be read."
        }
    }
}

/// Server-matching checks for circle pictures. Mirrors the `circle-avatars` bucket limits.
public enum CircleImagePolicy {
    public static let maxUploadBytes = 2 * 1024 * 1024
    public static let maxInputBytes = 25 * 1024 * 1024
    public static let outputDimension = 512

    public enum Sniffed: String, Sendable { case jpeg, png, heic }

    /// Identifies an image by its leading bytes, never by file name.
    public static func sniff(_ data: Data) -> Sniffed? {
        let b = [UInt8](data.prefix(12))
        if b.count >= 3, b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF {
            return .jpeg
        }
        if b.count >= 8, Array(b[0 ..< 8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
            return .png
        }
        if b.count >= 12, Array(b[4 ..< 8]) == Array("ftyp".utf8) {
            let brand = String(decoding: b[8 ..< 12], as: UTF8.self)
            if ["heic", "heix", "mif1", "msf1", "hevc"].contains(brand) {
                return .heic
            }
        }
        return nil
    }

    public static func validateInput(_ data: Data) throws {
        guard !data.isEmpty else { throw CircleImageError.empty }
        guard data.count <= maxInputBytes else { throw CircleImageError.tooLarge(limitBytes: maxInputBytes) }
        guard sniff(data) != nil else { throw CircleImageError.unsupportedType }
    }

    /// Uploads are always JPEG or PNG under the limit.
    public static func validateUpload(_ data: Data) throws {
        guard !data.isEmpty else { throw CircleImageError.empty }
        guard let kind = sniff(data), kind != .heic else { throw CircleImageError.unsupportedType }
        guard data.count <= maxUploadBytes else { throw CircleImageError.tooLarge(limitBytes: maxUploadBytes) }
    }
}

/// Where the square picture is cut from a source photo. Pure geometry so it can be tested.
///
/// `zoom` 1 shows the largest centred square; larger values zoom in. `offsetX`/`offsetY` are how
/// far the photo has been dragged, as a fraction of the crop square's side (right/down positive).
public struct CircleCrop: Sendable, Hashable {
    public static let maxZoom: Double = 5

    public var zoom: Double
    public var offsetX: Double
    public var offsetY: Double

    public init(zoom: Double = 1, offsetX: Double = 0, offsetY: Double = 0) {
        self.zoom = min(max(zoom, 1), Self.maxZoom)
        self.offsetX = offsetX
        self.offsetY = offsetY
    }

    public static let identity = CircleCrop()

    /// The largest drag that still keeps the photo covering the whole square.
    public func maxOffset(imageWidth: Double, imageHeight: Double) -> (x: Double, y: Double) {
        let short = min(imageWidth, imageHeight)
        guard short > 0 else { return (0, 0) }
        let side = short / zoom
        return (max(0, (imageWidth - side) / 2 / side), max(0, (imageHeight - side) / 2 / side))
    }

    /// The same crop with the drag kept inside the photo.
    public func clamped(imageWidth: Double, imageHeight: Double) -> CircleCrop {
        let limit = maxOffset(imageWidth: imageWidth, imageHeight: imageHeight)
        return CircleCrop(
            zoom: zoom,
            offsetX: min(max(offsetX, -limit.x), limit.x),
            offsetY: min(max(offsetY, -limit.y), limit.y)
        )
    }

    /// The square of the source photo, in pixels, that the picture is made from.
    public func sourceRect(imageWidth: Double, imageHeight: Double) -> (x: Double, y: Double, side: Double) {
        let short = min(imageWidth, imageHeight)
        let side = short / zoom
        let c = clamped(imageWidth: imageWidth, imageHeight: imageHeight)
        let centerX = imageWidth / 2 - c.offsetX * side
        let centerY = imageHeight / 2 - c.offsetY * side
        return (centerX - side / 2, centerY - side / 2, side)
    }
}
