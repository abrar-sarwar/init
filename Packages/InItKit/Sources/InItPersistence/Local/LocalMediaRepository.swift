import Foundation
import InItCore

/// Writes media into the local store's media directory. Files are owned by the signed-in user's
/// id prefix so a later account switch can clear them.
public struct LocalMediaRepository: MediaRepository {
    private let directory: URL

    public init(store: LocalStore) {
        directory = store.mediaDirectory
    }

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func store(_ data: Data, kind: MediaKind, fileExtension: String, ownerID: UserID) async throws -> URL {
        guard data.count <= kind.maxBytes else { throw MediaError.tooLarge(limitBytes: kind.maxBytes) }
        let safeExt = fileExtension.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !safeExt.isEmpty else { throw MediaError.unsupported }
        let name = "\(ownerID.rawValue.uuidString.prefix(8))-\(kind.rawValue)-\(UUID().uuidString.prefix(8)).\(safeExt)"
        let url = directory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            throw MediaError.storageFailed
        }
        return url
    }

    public func delete(_ url: URL) async {
        guard url.isFileURL, url.path.hasPrefix(directory.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
