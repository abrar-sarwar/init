import Foundation
import InItConfiguration
import InItCore
import Supabase

/// Direct messages on Supabase (migration 0014).
public struct SupabaseDirectMessageRepository: DirectMessageRepository {
    private struct ConversationRow: Decodable {
        let id: UUID
        let otherID: UUID
        let otherName: String
        let otherHandle: String
        let lastBody: String?
        let lastAt: Date?
        let lastSender: UUID?
    }

    private struct MessageRow: Decodable {
        let id: UUID
        let sender_id: UUID
        let body: String
        let sent_at: Date
    }

    private struct SendParameters: Encodable {
        let conversation: UUID
        let message_id: UUID
        let message_body: String
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let full = ISO8601DateFormatter()
            full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = full.date(from: text) ?? ISO8601DateFormatter().date(from: text) {
                return date
            }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unreadable date \(text)"))
        }
        return decoder
    }

    public func conversations(viewer: UserID) async throws -> [DirectConversation] {
        let api = try await database(viewer)
        let data = try await api.rpc("list_direct_conversations").execute().data
        let rows = try decoder().decode([ConversationRow].self, from: data)
        try verify(viewer)
        return rows.map { row in
            DirectConversation(
                id: DirectConversationID(row.id),
                other: FriendProfile(id: UserID(row.otherID), handle: row.otherHandle, displayName: row.otherName),
                lastBody: row.lastBody, lastAt: row.lastAt, lastFromViewer: row.lastSender == viewer.rawValue
            )
        }
    }

    public func conversation(with other: UserID, viewer: UserID) async throws -> DirectConversationID? {
        let api = try await database(viewer)
        let id: UUID? = try await api.rpc("direct_conversation_with", params: ["other": other.rawValue]).execute().value
        try verify(viewer)
        return id.map(DirectConversationID.init)
    }

    public func messages(in id: DirectConversationID, viewer: UserID) async throws -> [DirectMessage] {
        let api = try await database(viewer)
        let data = try await api.from("direct_messages").select("id,sender_id,body,sent_at")
            .eq("conversation_id", value: id.description).order("sent_at").limit(200).execute().data
        let rows = try decoder().decode([MessageRow].self, from: data)
        try verify(viewer)
        return rows.map { DirectMessage(id: $0.id, senderID: UserID($0.sender_id), body: $0.body, sentAt: $0.sent_at) }
    }

    public func send(_ body: String, id: UUID, in conversation: DirectConversationID, viewer: UserID) async throws {
        let api = try await database(viewer)
        let sent: Bool = try await api.rpc("send_direct_message", params: SendParameters(
            conversation: conversation.rawValue, message_id: id, message_body: body
        )).execute().value
        try verify(viewer)
        guard sent else { throw RepositoryError.unauthorized }
    }

    private func verify(_ viewer: UserID) throws {
        guard client.auth.currentUser?.id == viewer.rawValue else { throw RepositoryError.unauthorized }
    }

    private func database(_ viewer: UserID) async throws -> PostgrestClient {
        let session = try await client.auth.session
        guard session.user.id == viewer.rawValue else { throw RepositoryError.unauthorized }
        return PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }
}
