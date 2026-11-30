import Foundation

/// Where someone is in onboarding and what they have answered so far.
///
/// Saved after every step so an interrupted onboarding picks up where it stopped. It holds only
/// what the person typed or tapped: nothing here is a credential, and it is deleted once the
/// profile is created.
public struct OnboardingDraft: Sendable, Codable, Hashable {
    public var schemaVersion: Int
    public var scene: OnboardingScene
    public var displayName: String
    public var handle: String
    public var useProviderPhoto: Bool
    /// A picture the person picked themselves, already stored by the media repository.
    public var photoURL: URL?
    /// In the order they were picked.
    public var interests: [GoalCategory]
    /// The real goal created in the first-goal scene. It lives in the goal repository; this is only
    /// a pointer so the scene can show it again after a relaunch.
    public var goalID: GoalID?
    public var appearance: MiloAppearance
    public var participation: ParticipationPreference?
    public var updatedAt: Date

    public init(
        scene: OnboardingScene = .meetMilo,
        displayName: String = "",
        handle: String = "",
        useProviderPhoto: Bool = true,
        photoURL: URL? = nil,
        interests: [GoalCategory] = [],
        goalID: GoalID? = nil,
        appearance: MiloAppearance = .default,
        participation: ParticipationPreference? = nil,
        updatedAt: Date = Date()
    ) {
        schemaVersion = Self.currentSchemaVersion
        self.scene = scene
        self.displayName = displayName
        self.handle = handle
        self.useProviderPhoto = useProviderPhoto
        self.photoURL = photoURL
        self.interests = interests
        self.goalID = goalID
        self.appearance = appearance
        self.participation = participation
        self.updatedAt = updatedAt
    }

    public static let currentSchemaVersion = 1

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case scene
        case displayName
        case handle
        case useProviderPhoto
        case photoURL
        case interests
        case goalID
        case appearance
        case participation
        case updatedAt
    }

    /// Tolerant of missing and unknown fields so a draft written by another build still opens.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        scene = (try? c.decodeIfPresent(OnboardingScene.self, forKey: .scene)) ?? .meetMilo
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
        useProviderPhoto = try c.decodeIfPresent(Bool.self, forKey: .useProviderPhoto) ?? true
        photoURL = try? c.decodeIfPresent(URL.self, forKey: .photoURL)
        // An interest this build doesn't know is dropped rather than failing the whole draft.
        let rawInterests = try c.decodeIfPresent([String].self, forKey: .interests) ?? []
        interests = rawInterests.compactMap(GoalCategory.init(rawValue:))
        goalID = try c.decodeIfPresent(GoalID.self, forKey: .goalID)
        appearance = try c.decodeIfPresent(MiloAppearance.self, forKey: .appearance) ?? .default
        participation = try? c.decodeIfPresent(ParticipationPreference.self, forKey: .participation)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
    }

    /// The scene to resume at. Never the last one: finishing is always a deliberate tap, and the
    /// answers a later scene depends on must still be there.
    public var resumeScene: OnboardingScene {
        if scene.index > OnboardingScene.name.index, !Self.hasIdentity(displayName: displayName, handle: handle) {
            return .name
        }
        if scene.index > OnboardingScene.interests.index, interests.isEmpty {
            return .interests
        }
        return scene
    }

    static func hasIdentity(displayName: String, handle: String) -> Bool {
        !displayName.trimmingCharacters(in: .whitespaces).isEmpty && UserProfile.isValidHandle(handle)
    }
}

/// Keeps onboarding drafts, one per account, on the device.
public protocol OnboardingDraftStoring: Sendable {
    func draft(for userID: UserID) async -> OnboardingDraft?
    func save(_ draft: OnboardingDraft, for userID: UserID) async
    func clear(for userID: UserID) async
}
