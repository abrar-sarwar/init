import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing

@Suite("Clips")
struct VideoTests {
    private func makeRepo(seed: [VideoPost] = []) -> LocalVideoRepository {
        LocalVideoRepository(
            store: LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("vid-\(UUID().uuidString)")),
            seed: seed
        )
    }

    @Test("Publishing enforces caption and daily limits and never trusts client like counts or sample flags")
    func publishing() async throws {
        let repo = makeRepo()
        let author = UserID()
        let now = Date()
        try await repo.publish(VideoPost(authorID: author, caption: "hello", likedBy: [UserID()], isSample: true), now: now)
        let stored = try #require(try await repo.feed(for: author).first)
        #expect(stored.likedBy.isEmpty)
        #expect(stored.isSample == false)
        await #expect(throws: VideoError.captionTooLong) {
            try await repo.publish(VideoPost(authorID: author, caption: String(repeating: "x", count: 201)), now: now)
        }
        for _ in 1 ..< VideoLimits.maxUploadsPerDay {
            try await repo.publish(VideoPost(authorID: author, caption: "again"), now: now)
        }
        await #expect(throws: VideoError.dailyLimitReached) { try await repo.publish(
            VideoPost(authorID: author, caption: "one more"),
            now: now
        ) }
    }

    @Test("Likes toggle, only authors delete, and reporting hides a clip for the reporter only")
    func interactions() async throws {
        let now = Date()
        let repo = makeRepo(seed: DevelopmentFixtures.sampleClips(now: now))
        let viewer = UserID(), other = UserID()
        let post = try #require(try await repo.feed(for: viewer).first)
        try await repo.toggleLike(postID: post.id, by: viewer)
        #expect(try await repo.feed(for: viewer).first?.likedBy.contains(viewer) == true)
        try await repo.toggleLike(postID: post.id, by: viewer)
        #expect(try await repo.feed(for: viewer).first?.likedBy.contains(viewer) == false)
        await #expect(throws: VideoError.notAuthor) { try await repo.delete(postID: post.id, by: viewer) }
        try await repo.report(postID: post.id, by: viewer, reason: "test")
        try await repo.report(postID: post.id, by: viewer, reason: "again")
        #expect(await repo.reportCount(for: post.id) == 1)
        let visibleToViewer = try await repo.feed(for: viewer).contains { $0.id == post.id }
        let visibleToOther = try await repo.feed(for: other).contains { $0.id == post.id }
        #expect(!visibleToViewer)
        #expect(visibleToOther)
    }

    @Test("Saved clips and reported comments are isolated by viewer")
    func privateInteractions() async throws {
        let post = VideoPost(authorID: UserID(), caption: "Practice session")
        let repo = makeRepo(seed: [post])
        let me = UserID(), other = UserID()
        try await repo.setSaved(true, postID: post.id, by: me)
        #expect(try await repo.savedPosts(for: me) == [post.id])
        #expect(try await repo.savedPosts(for: other).isEmpty)

        let comment = VideoComment(postID: post.id, authorID: other, text: "Nice work!", createdAt: Date())
        try await repo.addComment(comment)
        try await repo.addComment(comment)
        #expect(try await repo.comments(on: post.id, viewer: me) == [comment])
        try await repo.reportComment(comment.id, by: me)
        #expect(try await repo.comments(on: post.id, viewer: me).isEmpty)
        #expect(try await repo.comments(on: post.id, viewer: other) == [comment])
    }

    @Test("Sample clips are flagged and a journey becomes a private goal proposal")
    func journeys() throws {
        let clips = DevelopmentFixtures.sampleClips(now: Date())
        let allSample = clips.allSatisfy { $0.isSample && $0.videoURL == nil }
        #expect(allSample)
        let proposal = try #require(clips[0].journey?.proposal(crediting: "Theo"))
        let goal = proposal.makeGoal(ownerID: UserID())
        #expect(goal.visibility == .private)
        #expect(goal.category == .music)
        #expect(proposal.rationale.contains("Theo"))
    }
}
