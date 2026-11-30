import Foundation

/// Reels and everything people do with them, with the visibility, moderation and rate-limit rules in
/// one place so every store applies them the same way.
public struct ReelLibrary: Sendable, Codable, Hashable {
    public var schemaVersion = 1
    public var reels: [Reel] = []
    public var comments: [ReelComment] = []
    /// Keyed by user id.
    public var likes: [String: [ReelID]] = [:]
    public var saves: [String: [ReelID]] = [:]
    public var follows: [String: [UserID]] = [:]
    public var blocks: [String: [UserID]] = [:]
    public var reports: [ContentReport] = []

    /// Distinct reporters after which a reel leaves feeds until someone reviews it.
    public static let reportsBeforeHiding = 3

    public init(reels: [Reel] = []) {
        self.reels = reels
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case reels
        case comments
        case likes
        case saves
        case follows
        case blocks
        case reports
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        reels = try c.decodeIfPresent([Reel].self, forKey: .reels) ?? []
        comments = try c.decodeIfPresent([ReelComment].self, forKey: .comments) ?? []
        likes = try c.decodeIfPresent([String: [ReelID]].self, forKey: .likes) ?? [:]
        saves = try c.decodeIfPresent([String: [ReelID]].self, forKey: .saves) ?? [:]
        follows = try c.decodeIfPresent([String: [UserID]].self, forKey: .follows) ?? [:]
        blocks = try c.decodeIfPresent([String: [UserID]].self, forKey: .blocks) ?? [:]
        reports = try c.decodeIfPresent([ContentReport].self, forKey: .reports) ?? []
    }

    // MARK: Reading

    public func blocked(by userID: UserID) -> Set<UserID> {
        Set(blocks[userID.description] ?? [])
    }

    public func following(of userID: UserID) -> Set<UserID> {
        Set(follows[userID.description] ?? [])
    }

    public func liked(by userID: UserID) -> Set<ReelID> {
        Set(likes[userID.description] ?? [])
    }

    public func saved(by userID: UserID) -> Set<ReelID> {
        Set(saves[userID.description] ?? [])
    }

    public func likeCount(_ id: ReelID) -> Int {
        likes.values.filter { $0.contains(id) }.count
    }

    /// Whether `viewer` may see `reel` at all. Feeds, comments, likes and profiles all go through this.
    public func canSee(_ reel: Reel, viewer: UserID, circleIDs: Set<CircleID>) -> Bool {
        if reel.authorID == viewer {
            return reel.moderation != .removed
        }
        guard reel.moderation == .approved else { return false }
        // Blocking works both ways: neither side sees the other.
        if blocked(by: viewer).contains(reel.authorID) || blocked(by: reel.authorID).contains(viewer) {
            return false
        }
        if reports.contains(where: { $0.reporterID == viewer && $0.target == .reel(reel.id) }) {
            return false
        }
        switch reel.visibility {
        case .onlyMe: return false
        case .circles: return reel.circleID.map(circleIDs.contains) ?? false
        case .everyone: return true
        }
    }

    public func visibleReels(to viewer: UserID, circleIDs: Set<CircleID>) -> [Reel] {
        reels.filter { canSee($0, viewer: viewer, circleIDs: circleIDs) }
    }

    public func comments(on reelID: ReelID, viewer: UserID) -> [ReelComment] {
        let hidden = blocked(by: viewer)
        return comments.filter { $0.reelID == reelID && !hidden.contains($0.authorID) }.sorted { $0.createdAt < $1.createdAt }
    }

    // MARK: Publishing

    /// Stores a new reel. Anything meant for everyone starts in review and stays visible to its
    /// author only: unrestricted public posting is not open until moderation is staffed.
    public mutating func publish(_ reel: Reel, now: Date) throws -> Reel {
        guard reel.caption.count <= Reel.maxCaptionLength else { throw ReelError.tooLong }
        guard (Reel.minDuration ... Reel.maxDuration + 0.5).contains(reel.duration) else { throw ReelError.durationOutOfRange }
        let recent = reels.filter { $0.authorID == reel.authorID && !$0.isSample }.map(\.createdAt)
        if let wait = RateLimit.posts.retryAfter(previous: recent, now: now) {
            throw ReelError.rateLimited(retryAfter: wait)
        }
        var stored = reel
        stored.caption = reel.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        stored.moderation = reel.visibility == .everyone ? .pending : .approved
        stored.isSample = false
        reels.append(stored)
        return stored
    }

    public mutating func delete(_ id: ReelID, by userID: UserID) throws -> Reel {
        guard let reel = reels.first(where: { $0.id == id }) else { throw ReelError.notFound }
        guard reel.authorID == userID else { throw ReelError.notAllowed }
        reels.removeAll { $0.id == id }
        comments.removeAll { $0.reelID == id }
        for key in likes.keys {
            likes[key]?.removeAll { $0 == id }
        }
        for key in saves.keys {
            saves[key]?.removeAll { $0 == id }
        }
        return reel
    }

    public mutating func setVisibility(_ visibility: ReelVisibility, for id: ReelID, by userID: UserID) throws {
        guard let index = reels.firstIndex(where: { $0.id == id }) else { throw ReelError.notFound }
        guard reels[index].authorID == userID else { throw ReelError.notAllowed }
        reels[index].visibility = visibility
        if visibility == .everyone, reels[index].moderation == .approved, !reels[index].isSample {
            reels[index].moderation = .pending
        }
    }

    // MARK: Interactions

    private func requireVisible(_ id: ReelID, viewer: UserID, circleIDs: Set<CircleID>) throws -> Reel {
        guard let reel = reels.first(where: { $0.id == id }),
              canSee(reel, viewer: viewer, circleIDs: circleIDs) else { throw ReelError.notFound }
        return reel
    }

    private static func toggle(_ id: ReelID, in list: inout [ReelID]) -> Bool {
        if let index = list.firstIndex(of: id) {
            list.remove(at: index)
            return false
        }
        list.append(id)
        return true
    }

    @discardableResult
    public mutating func toggleLike(_ id: ReelID, by userID: UserID, circleIDs: Set<CircleID>) throws -> Bool {
        _ = try requireVisible(id, viewer: userID, circleIDs: circleIDs)
        return Self.toggle(id, in: &likes[userID.description, default: []])
    }

    @discardableResult
    public mutating func toggleSave(_ id: ReelID, by userID: UserID, circleIDs: Set<CircleID>) throws -> Bool {
        _ = try requireVisible(id, viewer: userID, circleIDs: circleIDs)
        return Self.toggle(id, in: &saves[userID.description, default: []])
    }

    @discardableResult
    public mutating func addComment(
        _ text: String,
        on id: ReelID,
        by userID: UserID,
        circleIDs: Set<CircleID>,
        now: Date
    ) throws -> ReelComment {
        _ = try requireVisible(id, viewer: userID, circleIDs: circleIDs)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ReelError.empty }
        guard trimmed.count <= ReelComment.maxLength else { throw ReelError.tooLong }
        if let wait = RateLimit.comments.retryAfter(previous: comments.filter { $0.authorID == userID }.map(\.createdAt), now: now) {
            throw ReelError.rateLimited(retryAfter: wait)
        }
        let comment = ReelComment(reelID: id, authorID: userID, text: trimmed, createdAt: now)
        comments.append(comment)
        return comment
    }

    /// A comment can be removed by whoever wrote it or by the reel's author.
    public mutating func deleteComment(_ id: UUID, by userID: UserID) throws {
        guard let comment = comments.first(where: { $0.id == id }) else { throw ReelError.notFound }
        let reelAuthor = reels.first { $0.id == comment.reelID }?.authorID
        guard comment.authorID == userID || reelAuthor == userID else { throw ReelError.notAllowed }
        comments.removeAll { $0.id == id }
    }

    /// Records a report once per reporter and target. Enough distinct reporters hide a reel from feeds.
    public mutating func report(_ target: ContentReport.Target, reason: ReportReason, by userID: UserID, now: Date) throws {
        if reports.contains(where: { $0.reporterID == userID && $0.target == target }) {
            return
        }
        if let wait = RateLimit.reports.retryAfter(previous: reports.filter { $0.reporterID == userID }.map(\.createdAt), now: now) {
            throw ReelError.rateLimited(retryAfter: wait)
        }
        if case let .user(reported) = target, reported == userID {
            throw ReelError.notAllowed
        }
        reports.append(ContentReport(reporterID: userID, target: target, reason: reason, createdAt: now))
        if case let .reel(id) = target, let index = reels.firstIndex(where: { $0.id == id }) {
            let reporters = Set(reports.filter { $0.target == target }.map(\.reporterID))
            if reporters.count >= Self.reportsBeforeHiding, reels[index].moderation == .approved {
                reels[index].moderation = .hidden
            }
        }
    }

    /// Blocking also unfollows in both directions.
    public mutating func setBlocked(_ blocked: Bool, user: UserID, by userID: UserID) throws {
        guard user != userID else { throw ReelError.notAllowed }
        var list = blocks[userID.description] ?? []
        list.removeAll { $0 == user }
        if blocked {
            list.append(user)
            follows[userID.description]?.removeAll { $0 == user }
            follows[user.description]?.removeAll { $0 == userID }
        }
        blocks[userID.description] = list
    }

    @discardableResult
    public mutating func toggleFollow(_ user: UserID, by userID: UserID) throws -> Bool {
        guard user != userID, !blocked(by: userID).contains(user), !blocked(by: user).contains(userID) else { throw ReelError.notAllowed }
        var list = follows[userID.description] ?? []
        defer { follows[userID.description] = list }
        if let index = list.firstIndex(of: user) {
            list.remove(at: index)
            return false
        }
        list.append(user)
        return true
    }
}

// MARK: - Feed

public enum ReelFeedMode: String, Sendable, CaseIterable, Identifiable {
    case forYou
    case following
    case circles
    case journeys
    case challenges

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .forYou: "For you"
        case .following: "Following"
        case .circles: "Circles"
        case .journeys: "Journeys"
        case .challenges: "Challenges"
        }
    }
}

/// What the ranker may know about the viewer. Deliberately small: interests they stated, the
/// non-sensitive areas of their goals, who they follow and which circles they're in. No health
/// readings, no locations, and nothing about sensitive goals.
public struct ReelFeedContext: Sendable {
    public var viewerID: UserID
    public var interests: Set<GoalCategory>
    public var goalCategories: Set<GoalCategory>
    public var circleIDs: Set<CircleID>
    public var following: Set<UserID>
    public var likedCategories: [GoalCategory: Int]
    public var seen: Set<ReelID>
    public var now: Date

    public init(
        viewerID: UserID,
        interests: Set<GoalCategory> = [],
        goalCategories: Set<GoalCategory> = [],
        circleIDs: Set<CircleID> = [],
        following: Set<UserID> = [],
        likedCategories: [GoalCategory: Int] = [:],
        seen: Set<ReelID> = [],
        now: Date
    ) {
        self.viewerID = viewerID
        self.interests = interests
        // Sensitive areas are dropped here so they can never become a recommendation signal.
        self.goalCategories = goalCategories.filter { !$0.isSensitiveByDefault }
        self.circleIDs = circleIDs
        self.following = following
        self.likedCategories = likedCategories.filter { !$0.key.isSensitiveByDefault }
        self.seen = seen
        self.now = now
    }
}

/// A simple, explainable, deterministic ranking. Same inputs, same feed.
public enum ReelFeedRanker {
    public static func score(_ reel: Reel, context: ReelFeedContext, likeCount: Int) -> Double {
        var score = 0.0
        let categories = Set(reel.categories)
        score += min(6, 3 * Double(categories.intersection(context.interests).count))
        if !categories.isDisjoint(with: context.goalCategories) {
            score += 2
        }
        if let circle = reel.circleID, context.circleIDs.contains(circle) {
            score += 2
        }
        if context.following.contains(reel.authorID) {
            score += 2.5
        }
        score += min(2, 0.5 * Double(categories.reduce(0) { $0 + (context.likedCategories[$1] ?? 0) }))
        let ageDays = max(0, context.now.timeIntervalSince(reel.createdAt)) / 86_400
        score += 3 * exp(-ageDays / 7)
        if reel.isActionable {
            score += 1
        }
        score += min(1.5, 0.5 * log2(1 + Double(likeCount)))
        if context.seen.contains(reel.id) {
            score -= 1.5
        }
        return score
    }

    public static func rank(_ reels: [Reel], mode: ReelFeedMode, context: ReelFeedContext, likeCounts: [ReelID: Int] = [:]) -> [Reel] {
        let pool: [Reel] = switch mode {
        case .forYou: reels
        case .following: reels.filter { context.following.contains($0.authorID) }
        case .circles: reels.filter { $0.circleID.map(context.circleIDs.contains) ?? false }
        case .journeys: reels.filter { $0.journey != nil }
        case .challenges: reels.filter { $0.challengeID != nil }
        }
        let scored = pool.map { reel -> (reel: Reel, score: Double) in
            // Outside "For you" the order is simply newest first.
            (
                reel,
                mode == .forYou ? score(reel, context: context, likeCount: likeCounts[reel.id] ?? 0) : reel.createdAt.timeIntervalSince1970
            )
        }
        .sorted { lhs, rhs in
            lhs.score != rhs.score ? lhs.score > rhs.score : lhs.reel.id.description < rhs.reel.id.description
        }
        return mode == .forYou ? diversified(scored.map(\.reel)) : scored.map(\.reel)
    }

    /// Keeps the ranked order but avoids the same author twice in a row and more than two of the
    /// same area in a row, by pulling the next different reel forward when there is one.
    static func diversified(_ ranked: [Reel]) -> [Reel] {
        var remaining = ranked
        var result: [Reel] = []
        while !remaining.isEmpty {
            let lastAuthor = result.last?.authorID
            let recentCategories = result.suffix(2).map { $0.categories.first }
            let repeatedCategory = recentCategories.count == 2 && recentCategories[0] == recentCategories[1] ? recentCategories[0] : nil
            let index = remaining.firstIndex { candidate in
                candidate.authorID != lastAuthor && (repeatedCategory == nil || candidate.categories.first != repeatedCategory)
            } ?? remaining.firstIndex { $0.authorID != lastAuthor } ?? 0
            result.append(remaining.remove(at: index))
        }
        return result
    }
}

// MARK: - Storage

/// Reel storage. Every call names the viewer and the circles they belong to; the store decides what
/// they may see. Local in development. A real backend enforces the same rules with row-level
/// security and serves video from a streaming provider.
public protocol ReelRepository: Sendable {
    func library() async -> ReelLibrary
    func publish(_ reel: Reel, now: Date) async throws -> Reel
    func delete(_ id: ReelID, by userID: UserID) async throws -> Reel
    func setVisibility(_ visibility: ReelVisibility, for id: ReelID, by userID: UserID) async throws
    func toggleLike(_ id: ReelID, by userID: UserID, circleIDs: Set<CircleID>) async throws -> Bool
    func toggleSave(_ id: ReelID, by userID: UserID, circleIDs: Set<CircleID>) async throws -> Bool
    func addComment(_ text: String, on id: ReelID, by userID: UserID, circleIDs: Set<CircleID>, now: Date) async throws -> ReelComment
    func deleteComment(_ id: UUID, by userID: UserID) async throws
    func report(_ target: ContentReport.Target, reason: ReportReason, by userID: UserID, now: Date) async throws
    func setBlocked(_ blocked: Bool, user: UserID, by userID: UserID) async throws
    func toggleFollow(_ user: UserID, by userID: UserID) async throws -> Bool
}

/// The on-device `ReelRepository`: an actor around `ReelLibrary` with injected load and save.
public actor ReelLedger: ReelRepository {
    private var cache: ReelLibrary?
    private let seed: ReelLibrary
    private let load: @Sendable () async -> ReelLibrary?
    private let save: @Sendable (ReelLibrary) async -> Void
    /// Saves go to storage one at a time and in order, so an older state can never land last.
    private let saves = SerialGate()

    public init(
        seed: ReelLibrary = ReelLibrary(),
        load: @escaping @Sendable () async -> ReelLibrary? = { nil },
        save: @escaping @Sendable (ReelLibrary) async -> Void = { _ in }
    ) {
        self.seed = seed
        self.load = load
        self.save = save
    }

    public func library() async -> ReelLibrary {
        if let cache {
            return cache
        }
        let stored = await load()
        if let cache {
            return cache
        }
        let value = stored ?? seed
        cache = value
        if stored == nil, !seed.reels.isEmpty {
            let save = save
            await saves.run { await save(value) }
        }
        return value
    }

    /// Loads, applies one change, and persists it if anything changed. The change itself is
    /// synchronous, so two calls can't interleave inside it.
    private func mutate<T: Sendable>(_ change: (inout ReelLibrary) throws -> T) async throws -> T {
        _ = await library()
        var value = cache ?? seed
        let before = value
        let result = try change(&value)
        if value != before {
            cache = value
            let save = save
            let snapshot = value
            await saves.run { await save(snapshot) }
        }
        return result
    }

    public func publish(_ reel: Reel, now: Date) async throws -> Reel {
        try await mutate { try $0.publish(reel, now: now) }
    }

    public func delete(_ id: ReelID, by userID: UserID) async throws -> Reel {
        try await mutate { try $0.delete(id, by: userID) }
    }

    public func setVisibility(_ visibility: ReelVisibility, for id: ReelID, by userID: UserID) async throws {
        try await mutate { try $0.setVisibility(visibility, for: id, by: userID) }
    }

    public func toggleLike(_ id: ReelID, by userID: UserID, circleIDs: Set<CircleID>) async throws -> Bool {
        try await mutate { try $0.toggleLike(id, by: userID, circleIDs: circleIDs) }
    }

    public func toggleSave(_ id: ReelID, by userID: UserID, circleIDs: Set<CircleID>) async throws -> Bool {
        try await mutate { try $0.toggleSave(id, by: userID, circleIDs: circleIDs) }
    }

    public func addComment(
        _ text: String,
        on id: ReelID,
        by userID: UserID,
        circleIDs: Set<CircleID>,
        now: Date
    ) async throws -> ReelComment {
        try await mutate { try $0.addComment(text, on: id, by: userID, circleIDs: circleIDs, now: now) }
    }

    public func deleteComment(_ id: UUID, by userID: UserID) async throws {
        try await mutate { try $0.deleteComment(id, by: userID) }
    }

    public func report(_ target: ContentReport.Target, reason: ReportReason, by userID: UserID, now: Date) async throws {
        try await mutate { try $0.report(target, reason: reason, by: userID, now: now) }
    }

    public func setBlocked(_ blocked: Bool, user: UserID, by userID: UserID) async throws {
        try await mutate { try $0.setBlocked(blocked, user: user, by: userID) }
    }

    public func toggleFollow(_ user: UserID, by userID: UserID) async throws -> Bool {
        try await mutate { try $0.toggleFollow(user, by: userID) }
    }
}
