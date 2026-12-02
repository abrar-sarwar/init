import Foundation
import InItCore

public actor LocalVideoRepository: VideoRepository {
    struct Report: Codable, Sendable {
        let postID: VideoPostID
        let reporterID: UserID
        let reason: String
        let at: Date
    }

    struct Persisted: Codable, Sendable {
        var posts: [VideoPost] = []
        var reports: [Report] = []
        // Optional for stores created before Clips had comments and saves.
        var savedByUser: [UserID: Set<VideoPostID>]?
        var comments: [VideoComment]?
        var hiddenCommentsByUser: [UserID: Set<UUID>]?
    }

    private let store: LocalStore
    private let seed: [VideoPost]
    private var data: Persisted?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        data = nil
    }

    public init(store: LocalStore, seed: [VideoPost] = []) {
        self.store = store
        self.seed = seed
    }

    private func loaded() async -> Persisted {
        if let data {
            return data
        }
        var value = await store.load(Persisted.self, key: "videos") ?? Persisted()
        if let data {
            return data
        }
        if value.posts.isEmpty, !seed.isEmpty {
            value.posts = seed
            await store.save(value, key: "videos")
        }
        data = value
        return value
    }

    private func persist(_ value: Persisted) async {
        data = value
        await store.save(value, key: "videos")
    }

    public func feed(for viewer: UserID) async throws -> [VideoPost] {
        let value = await loaded()
        let hidden = Set(value.reports.filter { $0.reporterID == viewer }.map(\.postID))
        return value.posts.filter { !hidden.contains($0.id) }.sorted { $0.createdAt > $1.createdAt }
    }

    public func savedPosts(for viewer: UserID) async throws -> Set<VideoPostID> {
        await loaded().savedByUser?[viewer] ?? []
    }

    public func setSaved(_ saved: Bool, postID: VideoPostID, by viewer: UserID) async throws {
        var value = await loaded()
        guard Self.canRead(postID, viewer: viewer, in: value) else { throw RepositoryError.notFound }
        var byUser = value.savedByUser ?? [:]
        var ids = byUser[viewer] ?? []
        if saved {
            ids.insert(postID)
        } else {
            ids.remove(postID)
        }
        byUser[viewer] = ids
        value.savedByUser = byUser
        await persist(value)
    }

    public func comments(on postID: VideoPostID, viewer: UserID) async throws -> [VideoComment] {
        let value = await loaded()
        guard Self.canRead(postID, viewer: viewer, in: value) else { throw RepositoryError.notFound }
        let hidden = value.hiddenCommentsByUser?[viewer] ?? []
        return (value.comments ?? []).filter { $0.postID == postID && !hidden.contains($0.id) }
    }

    public func addComment(_ comment: VideoComment) async throws {
        guard !comment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              comment.text.count <= 300 else { throw VideoError.invalidComment }
        var value = await loaded()
        guard Self.canRead(comment.postID, viewer: comment.authorID, in: value) else { throw RepositoryError.notFound }
        var comments = value.comments ?? []
        guard !comments.contains(where: { $0.id == comment.id }) else { return }
        comments.append(comment)
        value.comments = comments
        await persist(value)
    }

    public func reportComment(_ id: UUID, by viewer: UserID) async throws {
        var value = await loaded()
        guard let comment = value.comments?.first(where: { $0.id == id }),
              Self.canRead(comment.postID, viewer: viewer, in: value) else { throw RepositoryError.notFound }
        var byUser = value.hiddenCommentsByUser ?? [:]
        byUser[viewer, default: []].insert(id)
        value.hiddenCommentsByUser = byUser
        await persist(value)
    }

    private static func canRead(_ id: VideoPostID, viewer: UserID, in value: Persisted) -> Bool {
        value.posts.contains { $0.id == id } && !value.reports.contains { $0.postID == id && $0.reporterID == viewer }
    }

    public func publish(_ post: VideoPost, now: Date) async throws {
        guard post.caption.count <= VideoLimits.maxCaptionLength else { throw VideoError.captionTooLong }
        var value = await loaded()
        let dayStart = Calendar.current.startOfDay(for: now)
        let today = value.posts.filter { $0.authorID == post.authorID && $0.createdAt >= dayStart && !$0.isSample }.count
        guard today < VideoLimits.maxUploadsPerDay else { throw VideoError.dailyLimitReached }
        var stored = post
        stored.isSample = false
        stored.likedBy = []
        value.posts.append(stored)
        await persist(value)
    }

    public func toggleLike(postID: VideoPostID, by userID: UserID) async throws {
        var value = await loaded()
        guard let index = value.posts.firstIndex(where: { $0.id == postID }) else { throw RepositoryError.notFound }
        if let existing = value.posts[index].likedBy.firstIndex(of: userID) {
            value.posts[index].likedBy.remove(at: existing)
        } else {
            value.posts[index].likedBy.append(userID)
        }
        await persist(value)
    }

    public func delete(postID: VideoPostID, by userID: UserID) async throws {
        var value = await loaded()
        guard let post = value.posts.first(where: { $0.id == postID }) else { throw RepositoryError.notFound }
        guard post.authorID == userID else { throw VideoError.notAuthor }
        value.posts.removeAll { $0.id == postID }
        value.comments?.removeAll { $0.postID == postID }
        value.savedByUser = value.savedByUser?.mapValues { $0.subtracting([postID]) }
        await persist(value)
    }

    public func report(postID: VideoPostID, by userID: UserID, reason: String) async throws {
        var value = await loaded()
        guard value.posts.contains(where: { $0.id == postID }) else { throw RepositoryError.notFound }
        guard !value.reports.contains(where: { $0.postID == postID && $0.reporterID == userID }) else { return }
        value.reports.append(Report(postID: postID, reporterID: userID, reason: String(reason.prefix(200)), at: Date()))
        await persist(value)
    }

    public func reportCount(for postID: VideoPostID) async -> Int {
        await loaded().reports.filter { $0.postID == postID }.count
    }
}
