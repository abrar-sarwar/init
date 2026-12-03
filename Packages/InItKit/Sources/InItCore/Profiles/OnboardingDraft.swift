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
    /// Every commitment chosen so far, in order. Each is a real goal with a stable id, so resuming
    /// finds the same goals rather than making new ones. `goalID` is the first, kept for older drafts.
    public var goalIDs: [GoalID]
    /// The Apple Health step was shown and answered, either way. It records the tap, not what
    /// Health allowed: nothing about Health access or data is kept here.
    public var answeredAppleHealth: Bool
    /// Onboarding no longer asks for a look. Kept so one chosen in an earlier build is not lost.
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
        goalIDs: [GoalID] = [],
        answeredAppleHealth: Bool = false,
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
        self.goalIDs = goalIDs
        self.answeredAppleHealth = answeredAppleHealth
        self.appearance = appearance
        self.participation = participation
        self.updatedAt = updatedAt
    }

    public static let currentSchemaVersion = 3

    /// Scenes that existed in earlier builds, and where a draft that stopped on one carries on.
    private static let retiredScenes: [String: OnboardingScene] = [
        // Customizing Milo moved out of onboarding into the wardrobe.
        "personalize": .circles,
    ]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case scene
        case displayName
        case handle
        case useProviderPhoto
        case photoURL
        case interests
        case goalID
        case goalIDs
        case answeredAppleHealth
        case appearance
        case participation
        case updatedAt
    }

    /// Tolerant of missing and unknown fields so a draft written by another build still opens.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        let rawScene = try? c.decodeIfPresent(String.self, forKey: .scene)
        scene = rawScene.flatMap { OnboardingScene(rawValue: $0) ?? Self.retiredScenes[$0] } ?? .meetMilo
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
        useProviderPhoto = try c.decodeIfPresent(Bool.self, forKey: .useProviderPhoto) ?? true
        photoURL = try? c.decodeIfPresent(URL.self, forKey: .photoURL)
        // An interest this build doesn't know is dropped rather than failing the whole draft.
        let rawInterests = try c.decodeIfPresent([String].self, forKey: .interests) ?? []
        interests = rawInterests.compactMap(GoalCategory.init(rawValue:))
        goalID = try c.decodeIfPresent(GoalID.self, forKey: .goalID)
        goalIDs = (try? c.decodeIfPresent([GoalID].self, forKey: .goalIDs)) ?? []
        // Missing in drafts written before the step existed: they have not answered it.
        answeredAppleHealth = (try? c.decodeIfPresent(Bool.self, forKey: .answeredAppleHealth)) ?? false
        appearance = try c.decodeIfPresent(MiloAppearance.self, forKey: .appearance) ?? .default
        participation = try? c.decodeIfPresent(ParticipationPreference.self, forKey: .participation)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
    }

    /// Resumes at the saved scene, or at the earliest one whose answer a later scene still needs.
    public var resumeScene: OnboardingScene {
        if scene.index > OnboardingScene.name.index, displayName.trimmingCharacters(in: .whitespaces).isEmpty {
            return .name
        }
        if scene.index > OnboardingScene.username.index, !UserProfile.isValidHandle(handle) {
            return .username
        }
        if scene.index > OnboardingScene.interests.index, interests.isEmpty {
            return .interests
        }
        // Nobody gets past Apple Health without having seen it. This also catches drafts from
        // builds that had no such step, or that only offered it for some interests.
        if scene.index > OnboardingScene.appleHealth.index, !answeredAppleHealth {
            return .appleHealth
        }
        // The habit-education screen no longer exists; the ending tells that story now.
        return (scene == .habit || scene == .friends) ? .ready : scene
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
