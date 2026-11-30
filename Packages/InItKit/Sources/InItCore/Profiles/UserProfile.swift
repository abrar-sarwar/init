import Foundation

/// The public-facing identity of a user. Separate from authentication (`AuthSession`).
public struct UserProfile: Identifiable, Sendable, Codable, Hashable {
    public let id: UserID
    public var handle: String
    public var displayName: String
    public var bio: String?
    public var avatarURL: URL?
    public var bannerURL: URL?
    /// Identifier of the user's chosen theme. Resolved by the design system; `nil` means default.
    public var themeID: String?
    public let joinedAt: Date

    public init(
        id: UserID = UserID(),
        handle: String,
        displayName: String,
        bio: String? = nil,
        avatarURL: URL? = nil,
        bannerURL: URL? = nil,
        themeID: String? = nil,
        joinedAt: Date = Date()
    ) {
        self.id = id
        self.handle = handle
        self.displayName = displayName
        self.bio = bio
        self.avatarURL = avatarURL
        self.bannerURL = bannerURL
        self.themeID = themeID
        self.joinedAt = joinedAt
    }

    /// Up to two uppercase initials for avatar placeholders.
    public var initials: String {
        let parts = displayName.split(separator: " ").prefix(2)
        let letters = parts.compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }
}
