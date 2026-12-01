import Foundation

public typealias DirectConversationID = Identifier<DirectConversation>

/// A one-to-one conversation between two friends.
public struct DirectConversation: Identifiable, Sendable, Hashable {
    public let id: DirectConversationID
    public let other: FriendProfile
    public let lastBody: String?
    public let lastAt: Date?
    public let lastFromViewer: Bool

    public init(id: DirectConversationID, other: FriendProfile, lastBody: String?, lastAt: Date?, lastFromViewer: Bool) {
        self.id = id
        self.other = other
        self.lastBody = lastBody
        self.lastAt = lastAt
        self.lastFromViewer = lastFromViewer
    }
}

public struct DirectMessage: Identifiable, Sendable, Hashable {
    public let id: UUID
    public let senderID: UserID
    public let body: String
    public let sentAt: Date

    public init(id: UUID, senderID: UserID, body: String, sentAt: Date) {
        self.id = id
        self.senderID = senderID
        self.body = body
        self.sentAt = sentAt
    }

    public static let maxLength = 1000
}

/// Direct messages between friends (migration 0014). Only friends can start or send; a block
/// hides the conversation from both; a retried send (same id) is stored once.
public protocol DirectMessageRepository: Sendable {
    func conversations(viewer: UserID) async throws -> [DirectConversation]
    /// The conversation with a friend, started on first use. `nil` when they aren't a friend.
    func conversation(with other: UserID, viewer: UserID) async throws -> DirectConversationID?
    func messages(in id: DirectConversationID, viewer: UserID) async throws -> [DirectMessage]
    func send(_ body: String, id: UUID, in conversation: DirectConversationID, viewer: UserID) async throws
}
