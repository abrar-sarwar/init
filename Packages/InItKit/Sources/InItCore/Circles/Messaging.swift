import Foundation

public typealias MessageID = Identifier<CircleMessage>

/// One message in a circle's conversation. Announcements are admin posts shown distinctly.
public struct CircleMessage: Identifiable, Sendable, Codable, Hashable {
    public enum Kind: String, Sendable, Codable {
        case message
        case announcement
        case system
    }

    public let id: MessageID
    public let circleID: CircleID
    public let authorID: UserID
    public var text: String
    public let kind: Kind
    public let sentAt: Date
    public var replyTo: MessageID?
    public let cheerRecipientID: UserID?
    /// emoji → users who reacted
    public var reactions: [String: [UserID]]
    public var editedAt: Date?
    public var deletedAt: Date?

    public init(
        id: MessageID = MessageID(),
        circleID: CircleID,
        authorID: UserID,
        text: String,
        kind: Kind = .message,
        sentAt: Date = Date(),
        replyTo: MessageID? = nil,
        reactions: [String: [UserID]] = [:],
        editedAt: Date? = nil,
        deletedAt: Date? = nil,
        cheerRecipientID: UserID? = nil
    ) {
        self.id = id
        self.circleID = circleID
        self.authorID = authorID
        self.text = text
        self.kind = kind
        self.sentAt = sentAt
        self.replyTo = replyTo
        self.cheerRecipientID = cheerRecipientID
        self.reactions = reactions
        self.editedAt = editedAt
        self.deletedAt = deletedAt
    }

    public var isDeleted: Bool {
        deletedAt != nil
    }

    public static let maxLength = 1000
    /// The stored keys of the built-in reactions, in picker order. See `MessageReactionChoice`.
    public static let reactionChoices = MessageReactionChoice.allCases.map(\.key)
}

/// The built-in reactions to a chat message. Each is stored in `CircleMessage.reactions` under an
/// emoji key, as every earlier build wrote it, so old messages and other clients keep working; the
/// app draws a registry icon for it instead of the emoji. A key that isn't one of these (an older
/// build, another client) is shown exactly as stored.
public enum MessageReactionChoice: String, Sendable, CaseIterable, Identifiable {
    case love
    case fire
    case clap
    case strong
    case laugh
    case praise

    public var id: String {
        rawValue
    }

    /// The key in `CircleMessage.reactions`. Data, not interface: never change these.
    public var key: String {
        switch self {
        case .love: "\u{2764}\u{FE0F}" // stored-key
        case .fire: "\u{1F525}" // stored-key
        case .clap: "\u{1F44F}" // stored-key
        case .strong: "\u{1F4AA}" // stored-key
        case .laugh: "\u{1F602}" // stored-key
        case .praise: "\u{1F64C}" // stored-key
        }
    }

    public init?(key: String) {
        guard let match = Self.allCases.first(where: { $0.key == key }) else { return nil }
        self = match
    }

    public var label: String {
        switch self {
        case .love: "Love"
        case .fire: "On fire"
        case .clap: "Applause"
        case .strong: "Strong"
        case .laugh: "Funny"
        case .praise: "Hands up"
        }
    }
}

/// Reactions drawn with Milo's face instead of an emoji. They are stored alongside emoji
/// reactions under a `milo.` key, so older builds simply don't draw them and nothing breaks.
public enum MiloChatReaction: String, Sendable, CaseIterable, Identifiable {
    case celebration
    case encouragement
    case niceWork
    case letsGo
    case proud
    case thinking
    case excited

    public var id: String {
        rawValue
    }

    /// The key used in `CircleMessage.reactions`.
    public var key: String {
        "milo.\(rawValue)"
    }

    public init?(key: String) {
        guard key.hasPrefix("milo.") else { return nil }
        self.init(rawValue: String(key.dropFirst(5)))
    }

    public var label: String {
        switch self {
        case .celebration: "Celebration"
        case .encouragement: "You've got this"
        case .niceWork: "Nice work"
        case .letsGo: "Let's go"
        case .proud: "Proud of you"
        case .thinking: "Thinking of you"
        case .excited: "So excited"
        }
    }

    /// How Milo looks for this reaction.
    public var cue: MiloCue {
        switch self {
        case .celebration: .celebrating
        case .encouragement: .encouraging
        case .niceWork: .happy
        case .letsGo: .waving
        case .proud: .proud
        case .thinking: .thinking
        case .excited: .excited
        }
    }

    /// A short message that sends this reaction to someone by name.
    public func message(to name: String) -> String {
        switch self {
        case .celebration: "Celebrating with you, \(name)!"
        case .encouragement: "You've got this, \(name)."
        case .niceWork: "Nice work, \(name)!"
        case .letsGo: "Let's go, \(name)!"
        case .proud: "Proud of you, \(name)."
        case .thinking: "Thinking of you, \(name)."
        case .excited: "So excited for you, \(name)!"
        }
    }
}

public enum MessageError: Error, Sendable, Hashable, LocalizedError {
    case notMember
    case empty
    case tooLong
    case notAuthor

    public var errorDescription: String? {
        switch self {
        case .notMember: "Only members can post here."
        case .empty: "Write something first."
        case .tooLong: "Keep messages under \(CircleMessage.maxLength) characters."
        case .notAuthor: "You can only change your own messages."
        }
    }
}

/// Conversation storage + live updates. Local now; Supabase Realtime with RLS later (roadmap 03-15/16).
public protocol MessageRepository: Sendable {
    /// Newest `limit` messages at or before `before`, oldest first.
    func messages(in circleID: CircleID, before: Date?, limit: Int) async throws -> [CircleMessage]
    func messages(in circleID: CircleID, viewer: UserID, before: Date?, limit: Int) async throws -> [CircleMessage]
    func send(_ message: CircleMessage) async throws
    func edit(messageID: MessageID, text: String, by userID: UserID) async throws
    func delete(messageID: MessageID, by userID: UserID) async throws
    func toggleReaction(messageID: MessageID, emoji: String, by userID: UserID) async throws
    /// Emits the full current conversation whenever it changes.
    func updates(in circleID: CircleID) -> AsyncStream<[CircleMessage]>
}

public extension MessageRepository {
    /// Remote providers enforce viewer access with their authenticated session.
    func messages(in circleID: CircleID, viewer: UserID, before: Date?, limit: Int) async throws -> [CircleMessage] {
        try await messages(in: circleID, before: before, limit: limit)
    }
}

public struct ConversationPreference: Sendable, Codable, Equatable {
    public var lastReadAt: Date?
    public var isPinned: Bool

    public init(lastReadAt: Date? = nil, isPinned: Bool = false) {
        self.lastReadAt = lastReadAt
        self.isPinned = isPinned
    }
}

public protocol MessageInboxMetadataProviding: Sendable {
    func conversationPreference(for circleID: CircleID, viewer: UserID) async -> ConversationPreference?
    func markRead(through date: Date, in circleID: CircleID, viewer: UserID) async
    func setPinned(_ pinned: Bool, in circleID: CircleID, viewer: UserID) async
}
