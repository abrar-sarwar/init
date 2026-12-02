import Foundation

/// Which circle unlocks this person has already been shown, so each is celebrated once per member (and once per device that
/// has not seen it yet, never twice on the same one). Keys are `CircleAchievementUnlock.id`: a circle and an achievement.
public protocol CircleCelebrationStoring: Sendable {
    func seenKeys(viewer: UserID) async -> Set<String>
    func markSeen(_ keys: [String], viewer: UserID) async
}
