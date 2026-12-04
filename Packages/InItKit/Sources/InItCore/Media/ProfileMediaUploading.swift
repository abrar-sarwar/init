import Foundation

/// Where a person's own photo and banner are kept so other people can see them (ADR 0036, migration 0034): a
/// private bucket with one folder per person. Only the owner writes to their folder; a picture is shown through
/// a short-lived link, and never across a block.
public protocol ProfileMediaUploading: Sendable {
    /// Uploads a prepared JPEG into `owner`'s own folder and returns the stable https URL to save on the profile.
    /// `localCopy` is the same picture on this device: it is kept as a cache and shown to the owner while it exists.
    /// Throws for anyone but the signed-in person.
    func upload(_ jpeg: Data, kind: MediaKind, owner: UserID, localCopy: URL?) async throws -> URL
    /// Removes an uploaded picture from `owner`'s own folder (anything else is ignored) and returns the local copy
    /// that was kept for it, so the caller can remove that too.
    @discardableResult
    func remove(_ url: URL, owner: UserID) async -> URL?
    /// Whether `url` is a picture in this store (as opposed to a device file or another https picture).
    func manages(_ url: URL) -> Bool
    /// A URL that loads the picture now: the kept local copy, or a short-lived signed link. `nil` when it cannot be
    /// shown (removed, or across a block).
    func displayURL(for url: URL) async -> URL?
}

/// Object names in the `profile-media` bucket: `<owner uuid>/avatar-<random>.jpg` or `<owner uuid>/banner-<random>.jpg`,
/// the only shape the bucket's policies accept.
public enum ProfileMediaPath {
    public static let bucket = "profile-media"
    /// The path of a stored object's stable URL after the project URL.
    public static let urlPrefix = "storage/v1/object/authenticated/\(bucket)/"

    /// A new object name for `owner`'s picture of this kind; `nil` for a kind that is not a profile picture.
    public static func objectName(owner: UserID, kind: MediaKind, token: String = Self.token()) -> String? {
        let stem: String
        switch kind {
        case .avatar: stem = "avatar"
        case .banner: stem = "banner"
        default: return nil
        }
        return "\(folder(of: owner))/\(stem)-\(token).jpg"
    }

    /// The folder name the server compares with `auth.uid()::text` (lower-case).
    public static func folder(of owner: UserID) -> String {
        owner.rawValue.uuidString.lowercased()
    }

    /// Random, URL-safe, within the bucket's 8...64 character rule.
    public static func token() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// The stable URL saved on a profile for an object in `project`.
    public static func url(for objectName: String, project: URL) -> URL {
        project.appending(path: urlPrefix + objectName)
    }

    /// The object name inside a stable URL of `project`, if it is a well-formed profile picture.
    public static func objectName(in url: URL, project: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.host() == project.host() else { return nil }
        let path = url.path(percentEncoded: false)
        guard let range = path.range(of: "/" + urlPrefix) else { return nil }
        let name = String(path[range.upperBound...])
        return owner(of: name) == nil ? nil : name
    }

    /// The owner of a well-formed object name, as the bucket's policies read it; `nil` for anything else.
    public static func owner(of objectName: String) -> UserID? {
        let parts = objectName.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let uuid = UUID(uuidString: String(parts[0])),
              String(parts[0]) == uuid.uuidString.lowercased() else { return nil }
        let file = parts[1]
        guard file.hasSuffix(".jpg") else { return nil }
        let stem = file.dropLast(4)
        let token: Substring
        if stem.hasPrefix("avatar-") {
            token = stem.dropFirst(7)
        } else if stem.hasPrefix("banner-") {
            token = stem.dropFirst(7)
        } else {
            return nil
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        guard (8 ... 64).contains(token.count), token.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return UserID(uuid)
    }
}
