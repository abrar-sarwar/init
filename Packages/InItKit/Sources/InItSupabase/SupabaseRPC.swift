import Foundation
import InItConfiguration
import InItCore
import Supabase

/// One value in an RPC body. PostgREST picks a function by the keys it receives, so every parameter is sent,
/// `null` when empty (the same rule `RPCParameterEncodingTests` guards for the older repositories).
enum RPCValue: Encodable, Equatable {
    case string(String)
    case number(Double)
    case integer(Int)
    case bool(Bool)
    case strings([String])
    case null

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .integer(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case let .strings(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    static func uuid(_ value: UUID?) -> RPCValue {
        value.map { .string($0.uuidString) } ?? .null
    }

    static func text(_ value: String?) -> RPCValue {
        value.map(RPCValue.string) ?? .null
    }

    static func number(_ value: Double?) -> RPCValue {
        value.map(RPCValue.number) ?? .null
    }

    static func day(_ value: LocalDay) -> RPCValue {
        .string(value.key)
    }

    static func instant(_ value: Date) -> RPCValue {
        .string(ISO8601DateFormatter().string(from: value))
    }
}

/// A signed-in PostgREST connection acting as one person, shared by the group commitment and circle
/// activity repositories. It refuses to act as anyone but the account that is signed in.
struct SupabaseRPC {
    let client: SupabaseClient
    let configuration: SupabaseConfiguration

    func database(_ viewer: UserID) async throws -> PostgrestClient {
        let session = try await client.auth.session
        guard session.user.id == viewer.rawValue else { throw RepositoryError.unauthorized }
        return PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }

    func verify(_ viewer: UserID) throws {
        guard client.auth.currentUser?.id == viewer.rawValue else { throw RepositoryError.unauthorized }
    }

    static func decoder() -> JSONDecoder {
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

    /// Calls a function that answers true or false.
    func flag(_ name: String, _ params: [String: RPCValue], viewer: UserID) async throws -> Bool {
        let api = try await database(viewer)
        let result: Bool = try await api.rpc(name, params: params).execute().value
        try verify(viewer)
        return result
    }

    func rows<Row: Decodable>(
        _ name: String,
        _ params: [String: RPCValue],
        viewer: UserID,
        as _: Row.Type = Row.self
    ) async throws -> [Row] {
        let api = try await database(viewer)
        let data = try await api.rpc(name, params: params).execute().data
        try verify(viewer)
        return try Self.decoder().decode([Row].self, from: data)
    }

    static func snake(_ text: String) -> String {
        text.reduce(into: "") { result, character in
            if character.isUppercase {
                result += "_" + character.lowercased()
            } else {
                result.append(character)
            }
        }
    }

    static func camel(_ snake: String) -> String {
        let parts = snake.split(separator: "_")
        guard let first = parts.first else { return snake }
        return String(first) + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }
}
