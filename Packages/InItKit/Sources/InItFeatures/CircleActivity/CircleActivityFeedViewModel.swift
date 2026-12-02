import Foundation
import InItCore
import Observation

/// What a feed entry says, in plain words. Built from the event's own fields only, so it can never say more
/// than the event carries (no numbers about anyone's body).
public enum CircleActivityText {
    public static func sentence(for item: ActivityFeedItem, viewer: UserID) -> String {
        let event = item.event
        let who = event.actorID == viewer ? "You" : (item.actorName ?? "A member")
        let named = event.title.map { "“\($0)”" }
        switch event.kind {
        case .memberCompletedCommitment:
            return named.map { "\(who) kept \($0)" } ?? "\(who) kept a commitment"
        case .milestoneReached:
            let percent = event.milestonePercent.map { "\($0)%" } ?? "a milestone"
            return named.map { "The circle reached \(percent) of \($0)" } ?? "The circle reached \(percent) of its target"
        case .challengeStarted:
            return named.map { "\($0) started" } ?? "A commitment started"
        case .challengeCompleted:
            return named.map { "The circle completed \($0)" } ?? "The circle completed a commitment"
        case .achievementUnlocked:
            if event.isCircleAchievement {
                return named.map { "Your circle earned \($0)" } ?? "Your circle earned an achievement"
            }
            return named.map { "\(who) unlocked \($0)" } ?? "\(who) unlocked an achievement"
        case .focusSessionCompleted:
            return "\(who) finished a shared focus session"
        case .memberJoined:
            return event.actorID == viewer ? "You joined the circle" : "\(who) joined the circle"
        }
    }

    public static func symbol(for kind: CircleActivityKind) -> String {
        switch kind {
        case .memberCompletedCommitment: "checkmark.circle.fill"
        case .milestoneReached: "flag.fill"
        case .challengeStarted: "play.circle.fill"
        case .challengeCompleted: "party.popper.fill"
        case .achievementUnlocked: "rosette"
        case .focusSessionCompleted: "timer"
        case .memberJoined: "person.badge.plus"
        }
    }
}

@MainActor
@Observable
public final class CircleActivityFeedViewModel {
    public private(set) var state: LoadState<[ActivityFeedItem]> = .idle
    public private(set) var notice: String?
    public private(set) var preference: CircleNotificationPreference

    public let circleID: CircleID
    private let dependencies: AppDependencies
    private let limit: Int

    public init(circleID: CircleID, dependencies: AppDependencies, limit: Int = 40) {
        self.circleID = circleID
        self.dependencies = dependencies
        self.limit = limit
        preference = CircleNotificationPreference(circleID: circleID)
    }

    public var viewerID: UserID {
        dependencies.currentUserID
    }

    public func load() async {
        if state.value == nil {
            state = .loading
        }
        do {
            let items = try await dependencies.circleActivity.feed(circleID: circleID, viewer: viewerID, limit: limit)
            state = .loaded(items)
            preference = await (try? dependencies.circleActivity.preference(for: circleID, viewer: viewerID)) ?? preference
        } catch {
            state = .failed(message: "The circle's activity couldn't be loaded.")
        }
    }

    /// Opening the feed is reading it.
    public func markRead() async {
        try? await dependencies.circleActivity.markRead(circleID: circleID, viewer: viewerID)
    }

    /// A reaction is a toggle on one kind. Own events can't be reacted to; the daily cap is explained, not punished.
    public func toggle(_ kind: ReactionKind, on item: ActivityFeedItem) async {
        guard item.event.actorID != viewerID else { return }
        let turnOn = !item.viewerReactions.contains(kind)
        do {
            try await dependencies.circleActivity.setReaction(kind, on: item.event.id, in: circleID, isOn: turnOn, viewer: viewerID)
            notice = nil
        } catch let error as GroupCommitmentError {
            notice = error == .rateLimited ? "That's plenty of cheering for today. More tomorrow." : error.errorDescription
        } catch {
            notice = "That didn't go through."
        }
        if let items = try? await dependencies.circleActivity.feed(circleID: circleID, viewer: viewerID, limit: limit) {
            state = .loaded(items)
        }
    }

    public func setLevel(_ level: NotificationLevel) async {
        var updated = preference
        updated.level = level
        await save(updated)
    }

    /// Hides (or shows again) a kind of entry, for the viewer only.
    public func setKind(_ kind: CircleActivityKind, shown: Bool) async {
        var updated = preference
        if shown {
            updated.hiddenKinds.remove(kind)
        } else {
            updated.hiddenKinds.insert(kind)
        }
        await save(updated)
        await load()
    }

    /// Stops (or resumes) publishing a kind of entry about the viewer.
    public func setSharing(_ kind: CircleActivityKind, shared: Bool) async {
        var updated = preference
        if shared {
            updated.unsharedKinds.remove(kind)
        } else {
            updated.unsharedKinds.insert(kind)
        }
        await save(updated)
    }

    private func save(_ updated: CircleNotificationPreference) async {
        do {
            try await dependencies.circleActivity.setPreference(updated, viewer: viewerID)
            preference = updated
            notice = nil
        } catch {
            notice = "That setting didn't save."
        }
    }
}
