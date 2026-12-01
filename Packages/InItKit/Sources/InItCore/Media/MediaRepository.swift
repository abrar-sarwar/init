import Foundation

/// Stores user media (avatars, banners, clips). Local in development; Supabase Storage later.
public enum MediaKind: String, Sendable, Codable, CaseIterable {
    case avatar
    case banner
    case circleAvatar
    case circleBanner
    case video
    case thumbnail
    /// A photo kept with a meal record. Private, and kept on the device.
    case mealPhoto

    public var maxBytes: Int {
        switch self {
        case .video: 200 * 1024 * 1024
        default: 8 * 1024 * 1024
        }
    }
}

public enum MediaError: Error, Sendable, Hashable, LocalizedError {
    case tooLarge(limitBytes: Int)
    case unsupported
    case storageFailed

    public var errorDescription: String? {
        switch self {
        case let .tooLarge(limit): "That file is too large (limit \(limit / (1024 * 1024)) MB)."
        case .unsupported: "That file type isn't supported."
        case .storageFailed: "Couldn't save the file."
        }
    }
}

public protocol MediaRepository: Sendable {
    /// Persists bytes and returns a URL the app can load (file URL locally, HTTPS remotely).
    func store(_ data: Data, kind: MediaKind, fileExtension: String, ownerID: UserID) async throws -> URL
    func delete(_ url: URL) async
}
