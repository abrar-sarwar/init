import Foundation

public struct StoredVideo: Sendable, Hashable {
    public let fileName: String
    public let byteCount: Int

    public init(fileName: String, byteCount: Int) {
        self.fileName = fileName
        self.byteCount = byteCount
    }
}

public enum VideoStorageError: Error, Sendable, Hashable, LocalizedError {
    case unsupportedType
    case tooLarge(limitBytes: Int)
    case unreadable
    case writeFailed
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unsupportedType: "That file isn't a video InIt can use (MP4 or MOV)."
        case let .tooLarge(limit): "That video is too large (limit \(limit / (1024 * 1024)) MB). Trim it and try again."
        case .unreadable: "Couldn't read that video."
        case .writeFailed: "Couldn't save the video. Check your storage and try again."
        case .cancelled: "Upload cancelled."
        }
    }
}

/// Where reel video goes. One implementation today (files on this device). A streaming provider
/// (Mux, Cloudflare Stream, Supabase Storage) would be another, chosen and paid for deliberately.
public protocol VideoStorageProviding: Sendable {
    /// True when stored video never leaves this device. The UI says so wherever it publishes.
    var isLocalOnly: Bool { get }
    /// Copies or uploads the file, reporting progress 0…1.
    func store(fileAt source: URL, ownerID: UserID, progress: @escaping @Sendable (Double) -> Void) async throws -> StoredVideo
    func storeCover(_ data: Data, ownerID: UserID) async throws -> String
    /// A playable or displayable URL for a stored file name, or `nil` if it is gone.
    func url(forFileName fileName: String) -> URL?
    func delete(fileName: String) async
}

/// Stores video as files in a directory. Validates type and size before copying, copies in chunks
/// so progress is real, and never follows a name outside its directory.
public struct FileVideoStorage: VideoStorageProviding {
    public static let allowedExtensions: Set<String> = ["mp4", "mov", "m4v"]
    private let directory: URL
    private let maxBytes: Int

    public init(directory: URL, maxBytes: Int = MediaKind.video.maxBytes) {
        self.directory = directory
        self.maxBytes = maxBytes
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public var isLocalOnly: Bool {
        true
    }

    public func store(fileAt source: URL, ownerID: UserID, progress: @escaping @Sendable (Double) -> Void) async throws -> StoredVideo {
        let ext = source.pathExtension.lowercased()
        guard Self.allowedExtensions.contains(ext) else { throw VideoStorageError.unsupportedType }
        guard let size = (try? FileManager.default.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.intValue, size > 0 else {
            throw VideoStorageError.unreadable
        }
        guard size <= maxBytes else { throw VideoStorageError.tooLarge(limitBytes: maxBytes) }
        let name = "\(ownerID.rawValue.uuidString.prefix(8))-reel-\(UUID().uuidString.prefix(12)).\(ext)"
        let destination = directory.appendingPathComponent(name)
        guard let input = try? FileHandle(forReadingFrom: source) else { throw VideoStorageError.unreadable }
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil),
              let output = try? FileHandle(forWritingTo: destination) else {
            throw VideoStorageError.writeFailed
        }
        var written = 0
        progress(0)
        do {
            while true {
                if Task.isCancelled {
                    throw VideoStorageError.cancelled
                }
                guard let chunk = try input.read(upToCount: 512 * 1024), !chunk.isEmpty else { break }
                try output.write(contentsOf: chunk)
                written += chunk.count
                progress(min(1, Double(written) / Double(size)))
                await Task.yield()
            }
            try output.close()
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: destination)
            throw (error as? VideoStorageError) ?? VideoStorageError.writeFailed
        }
        progress(1)
        return StoredVideo(fileName: name, byteCount: written)
    }

    public func storeCover(_ data: Data, ownerID: UserID) async throws -> String {
        guard data.count <= MediaKind.thumbnail.maxBytes else { throw VideoStorageError.tooLarge(limitBytes: MediaKind.thumbnail.maxBytes) }
        let name = "\(ownerID.rawValue.uuidString.prefix(8))-cover-\(UUID().uuidString.prefix(12)).jpg"
        do {
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        } catch {
            throw VideoStorageError.writeFailed
        }
        return name
    }

    /// Only plain file names resolve; anything with a path separator is refused.
    public func url(forFileName fileName: String) -> URL? {
        guard !fileName.isEmpty, !fileName.contains("/"), !fileName.contains("..") else { return nil }
        let url = directory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func delete(fileName: String) async {
        guard let url = url(forFileName: fileName) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
