import Foundation
import InItConfiguration
import InItCore
import Supabase

/// The InIt AI gateway Edge Function (`supabase/functions/ai-gateway`). Calls are made with the
/// person's own session; the function verifies it and decides everything else server-side.
/// The app never holds a provider key.
public struct SupabaseAIGateway: AIGatewayClient {
    public static let functionName = "ai-gateway"
    private let client: SupabaseClient
    private let timeout: TimeInterval

    public init(client: SupabaseClient, timeout: TimeInterval = 25) {
        self.client = client
        self.timeout = timeout
    }

    struct ErrorBody: Decodable {
        let error: String
    }

    /// Maps a failure to the app's error. Pure, tested.
    static func map(_ error: any Error) -> AIGatewayError {
        if error is CancellationError {
            return .cancelled
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled: return .cancelled
            case .timedOut: return .timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed: return .offline
            default: return .unavailable
            }
        }
        if let functions = error as? FunctionsError {
            switch functions {
            case let .httpError(code, data):
                if let body = try? JSONDecoder().decode(ErrorBody.self, from: data) {
                    return AIGatewayError(code: body.error)
                }
                return code == 401 ? .unauthenticated : code == 404 ? .disabled : .unavailable
            case .relayError:
                return .unavailable
            }
        }
        if error is DecodingError {
            return .invalidResponse
        }
        return .unavailable
    }

    public func perform(_ request: AIGatewayRequest) async throws -> AIGatewayResponse {
        do {
            let session = try await client.auth.session
            let encoder = JSONEncoder()
            return try await client.functions.invoke(
                Self.functionName,
                options: FunctionInvokeOptions(
                    method: .post,
                    headers: ["Authorization": "Bearer \(session.accessToken)"],
                    body: request,
                    encoder: encoder,
                    timeoutInterval: timeout
                ),
                decoder: JSONDecoder()
            )
        } catch {
            if (error as? Auth.AuthError) != nil {
                throw AIGatewayError.unauthenticated
            }
            throw Self.map(error)
        }
    }
}

/// The person's AI settings in `ai_settings` (migration 0031). Row-level security keeps it theirs.
public struct SupabaseAISettingsStore: AISettingsStore {
    struct Row: Codable, Equatable {
        var user_id: String
        var external_processing: Bool
        var memory_enabled: Bool
        var accountability_style: String
        var consent_version: String
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    static func row(_ settings: AISettings, user: UserID) -> Row {
        Row(
            user_id: user.description.lowercased(),
            external_processing: settings.externalProcessing,
            memory_enabled: settings.memoryEnabled,
            accountability_style: settings.accountabilityStyle.rawValue,
            consent_version: settings.consentVersion
        )
    }

    static func settings(_ row: Row) -> AISettings {
        AISettings(
            externalProcessing: row.external_processing,
            memoryEnabled: row.memory_enabled,
            accountabilityStyle: AccountabilityStyle(rawValue: row.accountability_style) ?? .balanced,
            consentVersion: row.consent_version
        )
    }

    public func settings(for user: UserID) async throws -> AISettings {
        let api = try await database()
        let rows: [Row] = try await api.from("ai_settings")
            .select("user_id,external_processing,memory_enabled,accountability_style,consent_version")
            .eq("user_id", value: user.description.lowercased())
            .limit(1).execute().value
        return rows.first.map(Self.settings) ?? .off
    }

    public func save(_ settings: AISettings, for user: UserID) async throws {
        let api = try await database()
        try await api.from("ai_settings").upsert(Self.row(settings, user: user), onConflict: "user_id").execute()
    }

    /// `public.ai_access()` (migration 0044): the signed-in person's own status, nobody else's.
    public func access(for user: UserID) async -> AIAccess {
        guard let api = try? await database(),
              let value: String = try? await api.rpc("ai_access").execute().value
        else { return .unknown }
        return AIAccess(rawValue: value) ?? .unknown
    }

    private func database() async throws -> PostgrestClient {
        let session = try await client.auth.session
        return PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil
        )
    }
}

/// Approved memories in `ai_memories` (migration 0031). Every call is scoped to the signed-in person.
public struct SupabaseMiloMemoryRepository: MiloMemoryRepository {
    struct Row: Codable, Equatable {
        var id: String
        var user_id: String
        var kind: String
        var content: String
        var source: String
        var confidence: Double?
        var consent_status: String
        var created_at: Date
        var updated_at: Date
        var expires_at: Date?
    }

    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    static func row(_ memory: MiloMemory) -> Row {
        Row(
            id: memory.id.uuidString.lowercased(), user_id: memory.ownerID.description.lowercased(), kind: memory.kind.rawValue,
            content: memory.content, source: memory.source.rawValue, confidence: memory.confidence,
            consent_status: memory.consent.rawValue, created_at: memory.createdAt, updated_at: memory.updatedAt,
            expires_at: memory.expiresAt
        )
    }

    static func memory(_ row: Row) -> MiloMemory? {
        guard let id = UUID(uuidString: row.id), let owner = UUID(uuidString: row.user_id),
              let kind = MiloMemory.Kind(rawValue: row.kind), let source = MiloMemory.Source(rawValue: row.source),
              let consent = MiloMemory.Consent(rawValue: row.consent_status) else { return nil }
        return MiloMemory(
            id: id, ownerID: UserID(owner), kind: kind, content: row.content, source: source, confidence: row.confidence,
            consent: consent, createdAt: row.created_at, updatedAt: row.updated_at, expiresAt: row.expires_at
        )
    }

    public func memories(ownedBy owner: UserID) async throws -> [MiloMemory] {
        let rows: [Row] = try await database().from("ai_memories").select()
            .eq("user_id", value: owner.description.lowercased()).order("updated_at", ascending: false).execute().value
        return rows.compactMap(Self.memory).filter { $0.ownerID == owner }
    }

    public func save(_ memory: MiloMemory, by owner: UserID) async throws {
        guard memory.ownerID == owner else { throw MiloMemoryError.notOwner }
        try await database().from("ai_memories").upsert(Self.row(memory), onConflict: "id").execute()
    }

    public func delete(_ id: UUID, by owner: UserID) async throws {
        try await database().from("ai_memories").delete()
            .eq("id", value: id.uuidString.lowercased()).eq("user_id", value: owner.description.lowercased()).execute()
    }

    public func deleteAll(ownedBy owner: UserID) async throws {
        try await database().from("ai_memories").delete().eq("user_id", value: owner.description.lowercased()).execute()
    }

    private func database() async throws -> PostgrestClient {
        let session = try await client.auth.session
        let encoder = PostgrestClient.Configuration.jsonEncoder
        return PostgrestClient(
            url: configuration.url.appending(path: "rest/v1"),
            headers: ["apikey": configuration.anonKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil,
            encoder: encoder
        )
    }
}
