import Foundation
import InItCore

public struct CircleActivityBook: Codable, Sendable, Hashable {
    public var events: [CircleActivityEvent] = []
    public var reactions: [EventReaction] = []
    public var encouragements: [Encouragement] = []
    /// Keyed by "<circle>|<user>".
    public var preferences: [String: CircleNotificationPreference] = [:]
    public var readMarks: [String: Date] = [:]

    public init(
        events: [CircleActivityEvent] = [],
        reactions: [EventReaction] = [],
        encouragements: [Encouragement] = [],
        preferences: [String: CircleNotificationPreference] = [:],
        readMarks: [String: Date] = [:]
    ) {
        self.events = events
        self.reactions = reactions
        self.encouragements = encouragements
        self.preferences = preferences
        self.readMarks = readMarks
    }

    static func key(_ circleID: CircleID, _ user: UserID) -> String {
        "\(circleID)|\(user)"
    }
}

public struct ActivityEnvironment: Sendable {
    public var isMember: @Sendable (UserID, CircleID) async -> Bool
    public var circles: @Sendable (UserID) async -> [CircleID]
    public var hidden: @Sendable (UserID) async -> Set<UserID>
    public var name: @Sendable (UserID) async -> String?
    public var now: @Sendable () -> Date

    public init(
        isMember: @escaping @Sendable (UserID, CircleID) async -> Bool = { _, _ in false },
        circles: @escaping @Sendable (UserID) async -> [CircleID] = { _ in [] },
        hidden: @escaping @Sendable (UserID) async -> Set<UserID> = { _ in [] },
        name: @escaping @Sendable (UserID) async -> String? = { _ in nil },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.isMember = isMember
        self.circles = circles
        self.hidden = hidden
        self.name = name
        self.now = now
    }
}

/// On-device circle activity with the same rules the server applies: idempotent events, one reaction
/// per person per event per kind, daily caps, opt-outs, blocked people hidden, read marks per person.
public actor InMemoryCircleActivityRepository: CircleActivityRepository {
    private var book: CircleActivityBook?

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        book = nil
    }

    private let seed: CircleActivityBook
    private let environment: ActivityEnvironment
    private let load: @Sendable () async -> CircleActivityBook?
    private let save: @Sendable (CircleActivityBook) async -> Void
    private let saves = SerialGate()

    public init(
        seed: CircleActivityBook = CircleActivityBook(),
        environment: ActivityEnvironment = ActivityEnvironment(),
        load: @escaping @Sendable () async -> CircleActivityBook? = { nil },
        save: @escaping @Sendable (CircleActivityBook) async -> Void = { _ in }
    ) {
        self.seed = seed
        self.environment = environment
        self.load = load
        self.save = save
    }

    private func current() async -> CircleActivityBook {
        if let book {
            return book
        }
        let stored = await load()
        if let book {
            return book
        }
        let value = stored ?? seed
        book = value
        return value
    }

    private func commit(_ value: CircleActivityBook) async {
        book = value
        let save = save
        await saves.run { await save(value) }
    }

    private func requireMember(_ viewer: UserID, _ circleID: CircleID) async throws {
        guard await environment.isMember(viewer, circleID) else { throw GroupCommitmentError.notAllowed }
    }

    public func publish(_ event: CircleActivityEvent, viewer: UserID) async throws -> Bool {
        try await requireMember(viewer, event.circleID)
        if let actor = event.actorID, actor != viewer {
            throw GroupCommitmentError.notAllowed
        }
        var book = await current()
        if book.events.contains(where: { $0.circleID == event.circleID && $0.idempotencyKey == event.idempotencyKey }) {
            return false
        }
        if event.actorID != nil {
            let preference = book
                .preferences[CircleActivityBook.key(event.circleID, viewer)] ?? CircleNotificationPreference(circleID: event.circleID)
            guard preference.shares(event.kind) else { return false }
        }
        book.events.append(event)
        await commit(book)
        return true
    }

    public func feed(circleID: CircleID, viewer: UserID, limit: Int) async throws -> [ActivityFeedItem] {
        try await requireMember(viewer, circleID)
        let book = await current()
        let hidden = await environment.hidden(viewer)
        let preference = book.preferences[CircleActivityBook.key(circleID, viewer)] ?? CircleNotificationPreference(circleID: circleID)
        let events = book.events
            .filter {
                $0.circleID == circleID && ActivityRules.isVisible($0, to: viewer, hidden: hidden, hiddenKinds: preference.hiddenKinds)
            }
            .sorted { ($0.occurredAt, $0.id.uuidString) > ($1.occurredAt, $1.id.uuidString) }
            .prefix(max(0, limit))
        var items: [ActivityFeedItem] = []
        for event in events {
            let reactions = book.reactions.filter { $0.eventID == event.id && !hidden.contains($0.userID) }
            var counts: [ReactionKind: Int] = [:]
            for reaction in reactions {
                counts[reaction.kind, default: 0] += 1
            }
            let mine = Set(reactions.filter { $0.userID == viewer }.map(\.kind))
            let name: String? = if let actor = event.actorID {
                await environment.name(actor)
            } else {
                nil
            }
            items.append(ActivityFeedItem(event: event, actorName: name, reactionCounts: counts, viewerReactions: mine))
        }
        return items
    }

    public func setReaction(_ kind: ReactionKind, on eventID: UUID, in circleID: CircleID, isOn: Bool, viewer: UserID) async throws {
        try await requireMember(viewer, circleID)
        var book = await current()
        let hidden = await environment.hidden(viewer)
        let preference = book.preferences[CircleActivityBook.key(circleID, viewer)] ?? CircleNotificationPreference(circleID: circleID)
        guard let event = book.events.first(where: { $0.id == eventID && $0.circleID == circleID }),
              ActivityRules.isVisible(event, to: viewer, hidden: hidden, hiddenKinds: preference.hiddenKinds)
        else { throw GroupCommitmentError.notFound }
        if !isOn {
            book.reactions.removeAll { $0.eventID == eventID && $0.userID == viewer && $0.kind == kind }
            await commit(book)
            return
        }
        switch ActivityRules.reaction(kind, by: viewer, on: event, existing: book.reactions, now: environment.now()) {
        case .allowed:
            book.reactions.append(EventReaction(eventID: eventID, userID: viewer, kind: kind, createdAt: environment.now()))
            await commit(book)
        case .alreadyGiven:
            return
        case .ownEvent:
            throw GroupCommitmentError.notAllowed
        case .dailyLimit:
            throw GroupCommitmentError.rateLimited
        }
    }

    public func encourage(
        _ preset: EncouragementPreset,
        to recipient: UserID,
        in circleID: CircleID,
        commitmentID: GroupCommitmentID?,
        viewer: UserID
    ) async throws {
        try await requireMember(viewer, circleID)
        guard await environment.isMember(recipient, circleID), await !(environment.hidden(viewer)).contains(recipient) else {
            throw GroupCommitmentError.notAllowed
        }
        var book = await current()
        switch ActivityRules.encouragement(from: viewer, to: recipient, existing: book.encouragements, now: environment.now()) {
        case .allowed:
            book.encouragements.append(Encouragement(
                circleID: circleID, senderID: viewer, recipientID: recipient, commitmentID: commitmentID, preset: preset,
                sentAt: environment.now()
            ))
            await commit(book)
        case .toSelf:
            throw GroupCommitmentError.notAllowed
        case .alreadyEncouragedToday, .dailyLimit:
            throw GroupCommitmentError.rateLimited
        }
    }

    public func encouragementsReceived(in circleID: CircleID, viewer: UserID) async throws -> [Encouragement] {
        try await requireMember(viewer, circleID)
        let hidden = await environment.hidden(viewer)
        return await current().encouragements
            .filter { $0.circleID == circleID && $0.recipientID == viewer && !hidden.contains($0.senderID) }
            .sorted { $0.sentAt > $1.sentAt }
    }

    public func preference(for circleID: CircleID, viewer: UserID) async throws -> CircleNotificationPreference {
        try await requireMember(viewer, circleID)
        return await current().preferences[CircleActivityBook.key(circleID, viewer)] ?? CircleNotificationPreference(circleID: circleID)
    }

    public func setPreference(_ preference: CircleNotificationPreference, viewer: UserID) async throws {
        try await requireMember(viewer, preference.circleID)
        var book = await current()
        book.preferences[CircleActivityBook.key(preference.circleID, viewer)] = preference
        await commit(book)
    }

    public func markRead(circleID: CircleID, viewer: UserID) async throws {
        try await requireMember(viewer, circleID)
        var book = await current()
        let key = CircleActivityBook.key(circleID, viewer)
        // The mark only moves forward.
        book.readMarks[key] = max(book.readMarks[key] ?? .distantPast, environment.now())
        await commit(book)
    }

    public func unreadCounts(viewer: UserID) async throws -> [CircleID: Int] {
        let book = await current()
        let hidden = await environment.hidden(viewer)
        var result: [CircleID: Int] = [:]
        for circleID in await environment.circles(viewer) {
            let key = CircleActivityBook.key(circleID, viewer)
            let preference = book.preferences[key] ?? CircleNotificationPreference(circleID: circleID)
            let events = book.events.filter { $0.circleID == circleID && ActivityRules.isVisible(
                $0,
                to: viewer,
                hidden: hidden,
                hiddenKinds: preference.hiddenKinds
            ) }
            result[circleID] = ActivityRules.unreadCount(
                events: events, readAt: book.readMarks[key], viewer: viewer, hidden: hidden, hiddenKinds: preference.hiddenKinds
            )
        }
        return result
    }
}
