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
    }

    private let store: LocalStore
    private let seed: [VideoPost]
    private var data: Persisted?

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
