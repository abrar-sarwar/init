import Foundation
import InItCore

/// Writes media into the local store's media directory. Files are owned by the signed-in user's
/// id prefix so a later account switch can clear them.
public struct LocalMediaRepository: MediaRepository, LocalDataWiping {
    private let directory: URL

    public init(store: LocalStore) {
        directory = store.mediaDirectory
    }

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Removes this account's files (named with the first eight characters of the account id).
    public func wipeLocalData(for userID: UserID) async {
        let prefix = String(userID.rawValue.uuidString.prefix(8)) + "-"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    public func store(_ data: Data, kind: MediaKind, fileExtension: String, ownerID: UserID) async throws -> URL {
        guard data.count <= kind.maxBytes else { throw MediaError.tooLarge(limitBytes: kind.maxBytes) }
        let safeExt = fileExtension.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !safeExt.isEmpty else { throw MediaError.unsupported }
        let name = "\(ownerID.rawValue.uuidString.prefix(8))-\(kind.rawValue)-\(UUID().uuidString.prefix(8)).\(safeExt)"
        let url = directory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: LocalStore.writeOptions)
        } catch {
            throw MediaError.storageFailed
        }
        return url
    }

    /// Removes a file only when it sits directly in this media folder (after resolving `..` and `.`), so a stored URL
    /// can never remove anything else.
    public func delete(_ url: URL) async {
        guard Self.isInside(url, directory: directory) else { return }
        try? FileManager.default.removeItem(at: url.standardizedFileURL)
    }

    static func isInside(_ url: URL, directory: URL) -> Bool {
        guard url.isFileURL else { return false }
        let file = url.standardizedFileURL
        let name = file.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", name != "/" else { return false }
        return file.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path
    }
}
