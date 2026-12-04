import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Profile photos and banners in the private `profile-media` bucket (migration 0034), through the Storage client the
/// app already has. A profile keeps a stable URL (`…/storage/v1/object/authenticated/profile-media/<owner>/<file>`);
/// showing it asks for a short-lived signed link, which the bucket's policy refuses across a block. The owner's
/// own pictures are shown from the copy kept on this device while it exists.
public actor SupabaseProfileMediaStore: ProfileMediaUploading {
    /// How long a signed link lasts, and how long before its end a new one is asked for.
    static let linkLifetime = 6 * 60 * 60
    static let linkMargin: TimeInterval = 10 * 60

    private let client: SupabaseClient
    private let project: URL
    private let loadLocalCopies: @Sendable () async -> [URL: URL]
    private let saveLocalCopies: @Sendable ([URL: URL]) async -> Void
    private var localCopies: [URL: URL]?
    private var links: [String: (url: URL, expires: Date)] = [:]

    /// - Parameters:
    ///   - loadLocalCopies/saveLocalCopies: the stable URL → device file map, kept on this device.
    public init(
        client: SupabaseClient,
        configuration: SupabaseConfiguration,
        loadLocalCopies: @escaping @Sendable () async -> [URL: URL] = { [:] },
        saveLocalCopies: @escaping @Sendable ([URL: URL]) async -> Void = { _ in }
    ) {
        self.client = client
        project = configuration.url
        self.loadLocalCopies = loadLocalCopies
        self.saveLocalCopies = saveLocalCopies
    }

    private var bucket: StorageFileApi {
        client.storage.from(ProfileMediaPath.bucket)
    }

    private func signedInUser() async throws -> UserID {
        try await UserID(client.auth.session.user.id)
    }

    private func copies() async -> [URL: URL] {
        if let localCopies {
            return localCopies
        }
        let loaded = await loadLocalCopies()
        localCopies = loaded
        return loaded
    }

    private func setCopy(_ local: URL?, for url: URL) async {
        var map = await copies()
        map[url] = local
        localCopies = map
        await saveLocalCopies(map)
    }

    public func upload(_ jpeg: Data, kind: MediaKind, owner: UserID, localCopy: URL?) async throws -> URL {
        guard try await signedInUser() == owner else { throw RepositoryError.unauthorized }
        guard jpeg.count <= kind.maxBytes else { throw MediaError.tooLarge(limitBytes: kind.maxBytes) }
        guard let name = ProfileMediaPath.objectName(owner: owner, kind: kind) else { throw MediaError.unsupported }
        do {
            try await bucket.upload(name, data: jpeg, options: FileOptions(cacheControl: "86400", contentType: "image/jpeg", upsert: false))
        } catch {
            throw MediaError.storageFailed
        }
        let url = ProfileMediaPath.url(for: name, project: project)
        if let localCopy {
            await setCopy(localCopy, for: url)
        }
        return url
    }

    public func remove(_ url: URL, owner: UserID) async -> URL? {
        guard let name = ProfileMediaPath.objectName(in: url, project: project), ProfileMediaPath.owner(of: name) == owner,
              await (try? signedInUser()) == owner else { return nil }
        _ = try? await bucket.remove(paths: [name])
        links[name] = nil
        let local = await copies()[url]
        await setCopy(nil, for: url)
        return local
    }

    public nonisolated func manages(_ url: URL) -> Bool {
        ProfileMediaPath.objectName(in: url, project: project) != nil
    }

    public func displayURL(for url: URL) async -> URL? {
        guard let name = ProfileMediaPath.objectName(in: url, project: project) else { return url }
        if let local = await copies()[url], FileManager.default.fileExists(atPath: local.path) {
            return local
        }
        if let link = links[name], link.expires.timeIntervalSinceNow > Self.linkMargin {
            return link.url
        }
        guard let signed = try? await bucket.createSignedURL(path: name, expiresIn: Self.linkLifetime) else { return nil }
        links[name] = (signed, Date().addingTimeInterval(TimeInterval(Self.linkLifetime)))
        return signed
    }
}
