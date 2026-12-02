import Foundation
import InItCore

/// A refusal from the circle functions and policies (migration 0029), reduced to what the app needs: the message the server
/// raised (`circle_full`, `not_allowed`, ...) and its SQLSTATE. Carries no row data.
struct CircleServerError: Error, Equatable {
    let message: String
    let code: String?
}

/// One row of `my_circles()`, `discoverable_circles()` and `circle_detail()`: the typed `circle_card`. It has no invite code.
struct CircleCardRow: Codable, Equatable, Sendable {
    var id: UUID
    var ownerId: UUID
    var name: String
    var tagline: String?
    var about: String?
    var rules: String?
    var visibility: String
    var memberCount: Int
    var memberLimit: Int?
    var focusCategories: [String]
    var messageOfTheDay: String?
    var themeId: String?
    var podStyleId: String?
    var podDecorationId: String?
    var identityKind: String
    var avatarPath: String?
    var emblemId: String?
    var backgroundColorId: String?
    var foregroundColorId: String?
    var patternId: String?
    var initials: String?
    var isOfficial: Bool
    var leaderboardEnabled: Bool?
    var createdAt: Date
    var myRole: String?
    var myRequestPending: Bool
}

/// One row of `circle_members_public()`.
struct CircleMemberRow: Codable, Equatable, Sendable {
    var userId: UUID
    var memberRole: String
    var joinedAt: Date
    var handle: String?
    var displayName: String?
    var avatarUrl: String?
}

/// One row of `pending_circle_requests()`.
struct CircleRequestRow: Codable, Equatable, Sendable {
    var userId: UUID
    var handle: String?
    var displayName: String?
    var requestedAt: Date
}

/// What a circle owner may write when creating or editing (the columns of `circles` that are theirs to set). Nil encodes as
/// JSON null on purpose: clearing a tagline has to clear it.
struct CircleWrite: Encodable, Equatable, Sendable {
    var id: UUID?
    var ownerId: UUID?
    var name: String
    var tagline: String?
    var about: String?
    var rules: String?
    var visibility: String?
    var memberLimit: Int?
    var focusCategories: [String]?
    var messageOfTheDay: String?
    var themeId: String?
    var podStyleId: String?
    var leaderboardEnabled: Bool?
    var identityKind: String
    var avatarPath: String?
    var emblemId: String?
    var backgroundColorId: String?
    var foregroundColorId: String?
    var patternId: String?
    var initials: String?
    /// Admins may change only name, tagline and picture (the 0015 guard); owners send everything.
    var ownerFields: Bool

    private enum Keys: String, CodingKey {
        case id
        case name
        case tagline
        case about
        case rules
        case visibility
        case initials
        case ownerId = "owner_id"
        case memberLimit = "member_limit"
        case focusCategories = "focus_categories"
        case messageOfTheDay = "message_of_the_day"
        case themeId = "theme_id"
        case podStyleId = "pod_style_id"
        case leaderboardEnabled = "leaderboard_enabled"
        case identityKind = "identity_kind"
        case avatarPath = "avatar_path"
        case emblemId = "emblem_id"
        case backgroundColorId = "background_color_id"
        case foregroundColorId = "foreground_color_id"
        case patternId = "pattern_id"
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encodeIfPresent(ownerId, forKey: .ownerId)
        try c.encode(name, forKey: .name)
        try c.encode(tagline, forKey: .tagline)
        try c.encode(identityKind, forKey: .identityKind)
        try c.encode(avatarPath, forKey: .avatarPath)
        try c.encode(emblemId, forKey: .emblemId)
        try c.encode(backgroundColorId, forKey: .backgroundColorId)
        try c.encode(foregroundColorId, forKey: .foregroundColorId)
        try c.encode(patternId, forKey: .patternId)
        try c.encode(initials, forKey: .initials)
        guard ownerFields else { return }
        try c.encode(about, forKey: .about)
        try c.encode(rules, forKey: .rules)
        try c.encodeIfPresent(visibility, forKey: .visibility)
        try c.encode(memberLimit, forKey: .memberLimit)
        try c.encodeIfPresent(focusCategories, forKey: .focusCategories)
        try c.encode(messageOfTheDay, forKey: .messageOfTheDay)
        try c.encode(themeId, forKey: .themeId)
        try c.encode(podStyleId, forKey: .podStyleId)
        try c.encode(leaderboardEnabled, forKey: .leaderboardEnabled)
    }
}

/// Everything the circle repository asks of the server. `PostgrestCircleServer` makes these calls over HTTPS as the signed-in
/// person; tests substitute a simulation of the 0029 rules. Every call is made as `viewer`, who must be the signed-in account.
protocol CircleServing: Sendable {
    func myCircles(viewer: UserID) async throws -> [CircleCardRow]
    func discoverable(viewer: UserID) async throws -> [CircleCardRow]
    func detail(_ id: UUID, viewer: UserID) async throws -> CircleCardRow?
    /// `circle_invites` (RLS: members of circles that accept codes). Nil when the viewer may not read one.
    func inviteCode(_ id: UUID, viewer: UserID) async throws -> String?
    func create(_ circle: CircleWrite, viewer: UserID) async throws
    /// Returns false when no row was changed (the policy filtered the update away).
    func update(_ id: UUID, _ circle: CircleWrite, viewer: UserID) async throws -> Bool
    func members(_ id: UUID, viewer: UserID) async throws -> [CircleMemberRow]
    /// The circle id, or nil: the server's one uniform failure.
    func redeem(code: String, viewer: UserID) async throws -> UUID?
    func join(_ id: UUID, viewer: UserID) async throws
    func requestToJoin(_ id: UUID, viewer: UserID) async throws
    func pendingRequests(_ id: UUID, viewer: UserID) async throws -> [CircleRequestRow]
    func resolve(_ id: UUID, applicant: UUID, approve: Bool, viewer: UserID) async throws
    func leave(_ id: UUID, viewer: UserID) async throws
    func remove(_ id: UUID, member: UUID, viewer: UserID) async throws
    func transfer(_ id: UUID, to newOwner: UUID, viewer: UserID) async throws
    func regenerateInvite(_ id: UUID, viewer: UserID) async throws -> String
    /// `adopt_local_circle`: 'created' or 'exists'.
    func adopt(_ circle: CircleWrite, createdAt: Date, viewer: UserID) async throws -> String
}
