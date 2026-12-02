import InItCore
import SwiftUI

/// The real controls the walkthrough points at. Each is tagged where it is built, with
/// `.tutorialTarget(_:)`, so the spotlight follows the actual layout on every screen size.
enum TutorialTarget: Hashable, Sendable {
    case todayCommitments
    case newGoal
    case tabBar
    case circleActions
    case friendSearch
    case editProfile
}

struct TutorialTargetKey: PreferenceKey {
    static let defaultValue: [TutorialTarget: Anchor<CGRect>] = [:]

    static func reduce(value: inout [TutorialTarget: Anchor<CGRect>], nextValue: () -> [TutorialTarget: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Marks this view as something the walkthrough can highlight. Does nothing otherwise.
    func tutorialTarget(_ target: TutorialTarget) -> some View {
        anchorPreference(key: TutorialTargetKey.self, value: .bounds) { [target: $0] }
    }
}

/// How far someone is through the walkthrough, kept on the device so an interrupted tour resumes
/// and a finished or skipped one is not shown again. Only people who just finished onboarding get
/// it automatically; everyone else can replay it from Profile.
public struct TutorialProgress: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// Onboarding just finished: the tour is due.
        case pending
        case running
        case completed
        case skipped
    }

    public var status: Status
    public var step: Int

    public init(status: Status, step: Int = 0) {
        self.status = status
        self.step = step
    }

    public var isDue: Bool {
        status == .pending || status == .running
    }
}

public struct TutorialProgressStore: LocalDataWiping, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ user: UserID) -> String {
        "tutorial.progress.\(user.description)"
    }

    public func wipeLocalData(for userID: UserID) async {
        defaults.removeObject(forKey: key(userID))
    }

    public func load(for user: UserID) -> TutorialProgress? {
        defaults.data(forKey: key(user)).flatMap { try? JSONDecoder().decode(TutorialProgress.self, from: $0) }
    }

    public func save(_ progress: TutorialProgress, for user: UserID) {
        if let data = try? JSONEncoder().encode(progress) {
            defaults.set(data, forKey: key(user))
        }
    }

    /// Onboarding is done: the tour is due, unless it was already seen.
    public func markDue(for user: UserID) {
        if load(for: user)?.status != .completed {
            save(TutorialProgress(status: .pending), for: user)
        }
    }
}

private struct ReplayTutorialKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

public extension EnvironmentValues {
    /// Starts the walkthrough again, from Profile.
    var replayTutorial: @MainActor () -> Void {
        get { self[ReplayTutorialKey.self] }
        set { self[ReplayTutorialKey.self] = newValue }
    }
}
