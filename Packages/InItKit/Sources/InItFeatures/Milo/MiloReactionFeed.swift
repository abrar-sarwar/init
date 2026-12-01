import Foundation
import InItCore

/// A reaction Milo has ready to give, tied to the real event that caused it.
public struct PostedMiloReaction: Sendable, Hashable, Identifiable {
    public let key: String
    public let moment: MiloCelebrationMoment
    public let reaction: MiloReaction
    public let postedAt: Date

    public var id: String {
        key
    }
}

public extension Notification.Name {
    /// Posted (on any thread) when Milo has something new to say about a real event.
    static let miloReactionPosted = Notification.Name("InIt.miloReactionPosted")
}

/// Milo's reactions to real events, waiting to be spoken (ADR 0018).
///
/// The achievement publisher, the grant service and the growth center post here; screens only read.
/// Posting is keyed by the real event (`achievement:<id>`, `complete:<goal>:<period>`, ...), so a
/// replay, a retry or two callers add one reaction, and the feed holds at most a few, newest last, so
/// it can never become a backlog. It is advisory and in memory: nothing here changes goals, progress,
/// visibility or inventory.
public actor MiloReactionFeed {
    private var queue: [PostedMiloReaction] = []
    private var seen: Set<String> = []
    private var rotation = 0
    static let capacity = 4

    public init() {}

    /// Adds a reaction for `key` unless that event was already reacted to. Returns whether it was added.
    @discardableResult
    public func post(_ moment: MiloCelebrationMoment, key: String, at date: Date) -> Bool {
        guard seen.insert(key).inserted else { return false }
        rotation += 1
        queue.append(PostedMiloReaction(
            key: key, moment: moment, reaction: MiloMoments.celebrate(moment, index: rotation), postedAt: date
        ))
        if queue.count > Self.capacity {
            queue.removeFirst(queue.count - Self.capacity)
        }
        NotificationCenter.default.post(name: .miloReactionPosted, object: nil)
        return true
    }

    /// The oldest waiting reaction, removed from the feed.
    public func take() -> PostedMiloReaction? {
        queue.isEmpty ? nil : queue.removeFirst()
    }

    /// The oldest waiting reaction that `isWanted`, removed from the feed. Others stay for a screen that wants them.
    public func take(where isWanted: @Sendable (PostedMiloReaction) -> Bool) -> PostedMiloReaction? {
        guard let index = queue.firstIndex(where: isWanted) else { return nil }
        return queue.remove(at: index)
    }

    /// Drops waiting reactions whose key starts with `keyPrefix` (the event was celebrated another way).
    public func discard(keyPrefix: String) {
        queue.removeAll { $0.key.hasPrefix(keyPrefix) }
    }

    public func peek() -> PostedMiloReaction? {
        queue.first
    }

    public var pending: [PostedMiloReaction] {
        queue
    }
}
