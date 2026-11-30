import Foundation
import InItCore

/// Development message store with in-process live updates (stands in for Realtime).
public actor LocalMessageRepository: MessageRepository {
    private let store: LocalStore
    private let membership: any CircleManaging
    private var messages: [CircleMessage]?
    private let seed: [CircleMessage]
    private var listeners: [CircleID: [UUID: AsyncStream<[CircleMessage]>.Continuation]] = [:]

    public init(store: LocalStore, membership: any CircleManaging, seed: [CircleMessage] = []) {
        self.store = store
        self.membership = membership
        self.seed = seed
    }

    private func loaded() async -> [CircleMessage] {
        if let messages {
            return messages
        }
        var value = await store.load([CircleMessage].self, key: "messages") ?? []
        if let messages {
            return messages
        }
        if value.isEmpty, !seed.isEmpty {
            value = seed
            await store.save(value, key: "messages")
        }
        messages = value
        return value
    }

    private func persist(_ value: [CircleMessage], circleID: CircleID) async {
        messages = value
        await store.save(value, key: "messages")
        let snapshot = value.filter { $0.circleID == circleID }.sorted { $0.sentAt < $1.sentAt }
        for continuation in listeners[circleID, default: [:]].values {
            continuation.yield(snapshot)
        }
    }

    public func messages(in circleID: CircleID, before: Date?, limit: Int) async throws -> [CircleMessage] {
        let all = await loaded().filter { message in message.circleID == circleID && (before.map { message.sentAt < $0 } ?? true) }
            .sorted { $0.sentAt < $1.sentAt }
        return Array(all.suffix(limit))
    }

    public func send(_ message: CircleMessage) async throws {
        let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw MessageError.empty }
        guard text.count <= CircleMessage.maxLength else { throw MessageError.tooLong }
        guard await membership.membership(of: message.authorID, in: message.circleID).isMember else { throw MessageError.notMember }
        if message.kind == .announcement {
            guard case let .member(role) = await membership.membership(of: message.authorID, in: message.circleID),
                  role != .member else { throw MessageError.notMember }
        }
        var value = await loaded()
        var stored = message
        stored.text = text
        value.append(stored)
        await persist(value, circleID: message.circleID)
    }

    public func edit(messageID: MessageID, text: String, by userID: UserID) async throws {
        var value = await loaded()
        guard let index = value.firstIndex(where: { $0.id == messageID }) else { throw RepositoryError.notFound }
        guard value[index].authorID == userID else { throw MessageError.notAuthor }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MessageError.empty }
        value[index].text = trimmed
        value[index].editedAt = Date()
        await persist(value, circleID: value[index].circleID)
    }

    public func delete(messageID: MessageID, by userID: UserID) async throws {
        var value = await loaded()
        guard let index = value.firstIndex(where: { $0.id == messageID }) else { throw RepositoryError.notFound }
        let circleID = value[index].circleID
        var isAdmin = false
        if case let .member(role) = await membership.membership(of: userID, in: circleID) {
            isAdmin = role != .member
        }
        guard value[index].authorID == userID || isAdmin else { throw MessageError.notAuthor }
        value[index].deletedAt = Date()
        value[index].text = ""
        value[index].reactions = [:]
        await persist(value, circleID: circleID)
    }

    public func toggleReaction(messageID: MessageID, emoji: String, by userID: UserID) async throws {
        var value = await loaded()
        guard let index = value.firstIndex(where: { $0.id == messageID }) else { throw RepositoryError.notFound }
        guard await membership.membership(of: userID, in: value[index].circleID).isMember else { throw MessageError.notMember }
        var users = value[index].reactions[emoji] ?? []
        if let i = users.firstIndex(of: userID) {
            users.remove(at: i)
        } else {
            users.append(userID)
        }
        if users.isEmpty {
            value[index].reactions.removeValue(forKey: emoji)
        } else {
            value[index].reactions[emoji] = users
        }
        await persist(value, circleID: value[index].circleID)
    }

    public nonisolated func updates(in circleID: CircleID) -> AsyncStream<[CircleMessage]> {
        AsyncStream { continuation in
            let token = UUID()
            Task { await self.register(token, circleID: circleID, continuation: continuation) }
            continuation.onTermination = { _ in Task { await self.unregister(token, circleID: circleID) } }
        }
    }

    private func register(_ token: UUID, circleID: CircleID, continuation: AsyncStream<[CircleMessage]>.Continuation) async {
        listeners[circleID, default: [:]][token] = continuation
        let snapshot = await loaded().filter { $0.circleID == circleID }.sorted { $0.sentAt < $1.sentAt }
        continuation.yield(snapshot)
    }

    private func unregister(_ token: UUID, circleID: CircleID) {
        listeners[circleID]?.removeValue(forKey: token)
    }
}
