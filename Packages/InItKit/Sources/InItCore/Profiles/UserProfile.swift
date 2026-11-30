import Foundation

/// The public-facing identity of a user. Separate from authentication (`AuthSession`).
/// How the user wants to start: alone, with friends, or by finding a community.
public enum ParticipationPreference: String, Sendable, Codable, CaseIterable {
    case independently
    case withFriends
    case findCommunity

    public var title: String {
        switch self {
        case .independently: "On my own"
        case .withFriends: "With friends"
        case .findCommunity: "Find a community"
        }
    }

    public var detail: String {
        switch self {
        case .independently: "Quiet progress, just you and Milo."
        case .withFriends: "Invite people you know into a private circle."
        case .findCommunity: "Join people working on the same things."
        }
    }
}

public struct UserProfile: Identifiable, Sendable, Codable, Hashable {
    public let id: UserID
    public var handle: String
    public var displayName: String
    public var bio: String?
    public var avatarURL: URL?
    public var bannerURL: URL?
    /// Identifier of the user's chosen theme. Resolved by the design system; `nil` means default.
    public var themeID: String?
    public var interests: [GoalCategory]
    public var participation: ParticipationPreference?
    public var onboardingCompletedAt: Date?
    public var miloAppearance: MiloAppearance?
    public let joinedAt: Date

    public init(
        id: UserID = UserID(),
        handle: String,
        displayName: String,
        bio: String? = nil,
        avatarURL: URL? = nil,
        bannerURL: URL? = nil,
        themeID: String? = nil,
        interests: [GoalCategory] = [],
        participation: ParticipationPreference? = nil,
        onboardingCompletedAt: Date? = nil,
        joinedAt: Date = Date()
    ) {
        self.id = id
        self.handle = handle
        self.displayName = displayName
        self.bio = bio
        self.avatarURL = avatarURL
        self.bannerURL = bannerURL
        self.themeID = themeID
        self.interests = interests
        self.participation = participation
        self.onboardingCompletedAt = onboardingCompletedAt
        self.joinedAt = joinedAt
    }

    public var hasCompletedOnboarding: Bool {
        onboardingCompletedAt != nil
    }

    /// Handles are 3–20 characters: lowercase letters, digits, underscore or period, not starting with a period.
    public static func isValidHandle(_ handle: String) -> Bool {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789_.")
        return (3 ... 20).contains(handle.count) && handle.allSatisfy { allowed.contains($0) } && !handle.hasPrefix(".") && !handle
            .hasSuffix(".")
    }

    /// Up to two uppercase initials for avatar placeholders.
    public var initials: String {
        let parts = displayName.split(separator: " ").filter { $0.first?.isLetter ?? false }.prefix(2)
        let letters = parts.compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }
}
