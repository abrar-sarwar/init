import Foundation
import InItCore

/// The `profile-media` bucket in memory, with the bucket's rules: only the signed-in person writes, and only in
/// their own folder; JPEG data up to `MediaKind.maxBytes`. For previews and tests; can be told to fail.
public actor InMemoryProfileMediaStore: ProfileMediaUploading {
    public static let project = URL(string: "https://profile-media.invalid")!

    private let signedIn: UserID
    private(set) var objects: [String: Data] = [:]
    private var localCopies: [URL: URL] = [:]
    private var failsUploads = false
    private var blockedFromViewer: Set<UserID> = []

    public init(signedIn: UserID) {
        self.signedIn = signedIn
    }

    public func setFailsUploads(_ value: Bool) {
        failsUploads = value
    }

    /// People whose pictures the viewer can't load (a block in either direction).
    public func setBlocked(_ people: Set<UserID>) {
        blockedFromViewer = people
    }

    public var objectNames: [String] {
        objects.keys.sorted()
    }

    public func upload(_ jpeg: Data, kind: MediaKind, owner: UserID, localCopy: URL?) async throws -> URL {
        guard owner == signedIn else { throw RepositoryError.unauthorized }
        guard !failsUploads else { throw MediaError.storageFailed }
        guard jpeg.count <= kind.maxBytes else { throw MediaError.tooLarge(limitBytes: kind.maxBytes) }
        guard jpeg.starts(with: [0xFF, 0xD8]),
              let name = ProfileMediaPath.objectName(owner: owner, kind: kind) else { throw MediaError.unsupported }
        objects[name] = jpeg
        let url = ProfileMediaPath.url(for: name, project: Self.project)
        localCopies[url] = localCopy
        return url
    }

    /// Writes straight into a folder, as a client could try: refused outside the signed-in person's folder.
    public func write(_ jpeg: Data, objectName: String) throws {
        guard let owner = ProfileMediaPath.owner(of: objectName), owner == signedIn else { throw RepositoryError.unauthorized }
        objects[objectName] = jpeg
    }

    public func remove(_ url: URL, owner: UserID) async -> URL? {
        guard owner == signedIn, let name = ProfileMediaPath.objectName(in: url, project: Self.project),
              ProfileMediaPath.owner(of: name) == owner else { return nil }
        objects[name] = nil
        return localCopies.removeValue(forKey: ProfileMediaPath.url(for: name, project: Self.project))
    }

    public nonisolated func manages(_ url: URL) -> Bool {
        ProfileMediaPath.objectName(in: url, project: Self.project) != nil
    }

    public func displayURL(for url: URL) async -> URL? {
        guard manages(url) else { return url.isFileURL ? url : nil }
        guard let name = ProfileMediaPath.objectName(in: url, project: Self.project), objects[name] != nil,
              let owner = ProfileMediaPath.owner(of: name), !blockedFromViewer.contains(owner) else { return nil }
        if let local = localCopies[ProfileMediaPath.url(for: name, project: Self.project)],
           FileManager.default.fileExists(atPath: local.path) {
            return local
        }
        return ProfileMediaPath.url(for: name, project: Self.project)
    }
}
