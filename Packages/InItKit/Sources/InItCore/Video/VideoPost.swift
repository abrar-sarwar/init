import Foundation

public typealias VideoPostID = Identifier<VideoPost>

/// The goal behind a clip, so a viewer can start the same journey in one tap.
public struct JourneyTemplate: Sendable, Codable, Hashable {
    public var title: String
    public var category: GoalCategory
    public var target: GoalTarget
    public var milestones: [String]

    public init(title: String, category: GoalCategory, target: GoalTarget, milestones: [String] = []) {
        self.title = title
        self.category = category
        self.target = target
        self.milestones = milestones
    }

    public init(goal: Goal) {
        self.init(title: goal.title, category: goal.category, target: goal.target)
    }

    /// Adoption goes through the same proposal-and-approve path as Milo's suggestions.
    public func proposal(crediting author: String) -> GoalProposal {
        GoalProposal(
            title: title,
            category: category,
            target: target,
            rationale: "Inspired by \(author)'s journey. Make it yours: change anything before you start.",
            milestones: milestones
        )
    }
}

/// A short vertical clip. Clips exist to start journeys, not to maximise watch time.
public struct VideoPost: Identifiable, Sendable, Codable, Hashable {
    public let id: VideoPostID
    public let authorID: UserID
    public var caption: String
    /// `nil` for development sample posts, which have no footage and say so.
    public var videoURL: URL?
    public var journey: JourneyTemplate?
    public var circleID: CircleID?
    public var challengeID: ChallengeID?
    public var likedBy: [UserID]
    public let createdAt: Date
    public var isSample: Bool

    public init(
        id: VideoPostID = VideoPostID(),
        authorID: UserID,
        caption: String,
        videoURL: URL? = nil,
        journey: JourneyTemplate? = nil,
        circleID: CircleID? = nil,
        challengeID: ChallengeID? = nil,
        likedBy: [UserID] = [],
        createdAt: Date = Date(),
        isSample: Bool = false
    ) {
        self.id = id
        self.authorID = authorID
        self.caption = caption
        self.videoURL = videoURL
        self.journey = journey
        self.circleID = circleID
        self.challengeID = challengeID
        self.likedBy = likedBy
        self.createdAt = createdAt
        self.isSample = isSample
    }
}

public struct VideoComment: Identifiable, Sendable, Codable, Hashable {
    public let id: UUID
    public let postID: VideoPostID
    public let authorID: UserID
    public let text: String
    public let createdAt: Date

    public init(postID: VideoPostID, authorID: UserID, text: String, createdAt: Date) {
        id = UUID()
        self.postID = postID
        self.authorID = authorID
        self.text = text
        self.createdAt = createdAt
    }
}

public enum VideoLimits {
    public static let maxCaptionLength = 200
    public static let maxUploadsPerDay = 5
    public static let maxDurationSeconds: Double = 90
}

public enum VideoError: Error, Sendable, Hashable, LocalizedError {
    case captionTooLong
    case dailyLimitReached
    case notAuthor
    case tooLong
    case invalidComment

    public var errorDescription: String? {
        switch self {
        case .captionTooLong: "Keep captions under \(VideoLimits.maxCaptionLength) characters."
        case .dailyLimitReached: "You've posted \(VideoLimits.maxUploadsPerDay) clips today. Come back tomorrow."
        case .notAuthor: "You can only remove your own clips."
        case .invalidComment: "Comments must be between 1 and 300 characters."
        case .tooLong: "Clips can be up to \(Int(VideoLimits.maxDurationSeconds)) seconds."
        }
    }
}

/// Clip storage. Local in development; a hosted provider with moderation queues later (phase 09).
public protocol VideoRepository: Sendable {
    /// Newest first, excluding clips the viewer reported.
    func feed(for viewer: UserID) async throws -> [VideoPost]
    func savedPosts(for viewer: UserID) async throws -> Set<VideoPostID>
    func setSaved(_ saved: Bool, postID: VideoPostID, by viewer: UserID) async throws
    func comments(on postID: VideoPostID, viewer: UserID) async throws -> [VideoComment]
    func addComment(_ comment: VideoComment) async throws
    func reportComment(_ id: UUID, by viewer: UserID) async throws
    func publish(_ post: VideoPost, now: Date) async throws
    func toggleLike(postID: VideoPostID, by userID: UserID) async throws
    func delete(postID: VideoPostID, by userID: UserID) async throws
    /// Hides the clip for the reporter immediately and records the report for review.
    func report(postID: VideoPostID, by userID: UserID, reason: String) async throws
}
