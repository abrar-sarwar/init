import Foundation

/// Rewards from focusing with others, as things Milo's room gains. They are earned through the ordinary achievement
/// catalog, only ever added, and never taken back for a missed day.
public enum FocusRewards {
    /// The achievement that opens each environment that isn't open from the start.
    public static func unlockingAchievement(for environment: FocusEnvironment) -> AchievementID? {
        switch environment {
        case .matchaCafe: .focusTogether
        case .quietGarden: .lockedInTogether
        case .nightStudy: .deepWork
        case .cozyStudy, .rainyWindow, .minimal: nil
        }
    }

    public static func unlocked(by earned: Set<AchievementID>) -> Set<FocusEnvironment> {
        Set(FocusEnvironment.allCases.filter { env in
            env.isUnlockedByDefault || unlockingAchievement(for: env).map(earned.contains) == true
        })
    }

    /// What a locked environment asks for, in words.
    public static func requirement(for environment: FocusEnvironment) -> String? {
        guard let id = unlockingAchievement(for: environment), let definition = AchievementCatalog.definition(id) else { return nil }
        return "Earn \(definition.title): \(definition.detail.prefix(1).lowercased() + definition.detail.dropFirst())"
    }
}
