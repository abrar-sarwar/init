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
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.circleID = circleID
        self.authorID = authorID
        self.text = text
        self.kind = kind
        self.sentAt = sentAt
        self.replyTo = replyTo
        self.reactions = reactions
        self.editedAt = editedAt
        self.deletedAt = deletedAt
    }

    public var isDeleted: Bool {
        deletedAt != nil
    }

    public static let maxLength = 1000
    public static let reactionChoices = ["❤️", "🔥", "👏", "💪", "😂", "🙌"]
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
    func send(_ message: CircleMessage) async throws
    func edit(messageID: MessageID, text: String, by userID: UserID) async throws
    func delete(messageID: MessageID, by userID: UserID) async throws
    func toggleReaction(messageID: MessageID, emoji: String, by userID: UserID) async throws
    /// Emits the full current conversation whenever it changes.
    func updates(in circleID: CircleID) -> AsyncStream<[CircleMessage]>
}
