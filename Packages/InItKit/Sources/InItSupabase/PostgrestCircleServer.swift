import Foundation
import InItConfiguration
import InItCore
import Supabase

/// The HTTPS implementation of `CircleServing`: PostgREST as the signed-in person, token pinned per call (`SupabaseRPC`).
struct PostgrestCircleServer: CircleServing {
    private let rpc: SupabaseRPC

    init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        rpc = SupabaseRPC(client: client, configuration: configuration)
    }

    static func decoder() -> JSONDecoder {
        let decoder = SupabaseRPC.decoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    /// PostgREST reports a raised exception as `PostgrestError` (message = what the function raised). Anything else (no
    /// connection, cancellation) passes through untouched so the caller can tell "offline" from "refused".
    private static func translate(_ error: any Error) -> any Error {
        if let error = error as? PostgrestError {
            return CircleServerError(message: error.message, code: error.code)
        }
        return error
    }

    private func call<T: Decodable & Sendable>(
        _ name: String, _ params: [String: RPCValue], viewer: UserID, as _: T.Type = T.self
    ) async throws -> T {
        do {
            let api = try await rpc.database(viewer)
            let data = try await api.rpc(name, params: params).execute().data
            try rpc.verify(viewer)
            return try Self.decoder().decode(T.self, from: data)
        } catch {
            throw Self.translate(error)
        }
    }

    private func run(_ name: String, _ params: [String: RPCValue], viewer: UserID) async throws {
        do {
            let api = try await rpc.database(viewer)
            _ = try await api.rpc(name, params: params).execute()
            try rpc.verify(viewer)
        } catch {
            throw Self.translate(error)
        }
    }

    func myCircles(viewer: UserID) async throws -> [CircleCardRow] {
        try await call("my_circles", [:], viewer: viewer)
    }

    func discoverable(viewer: UserID) async throws -> [CircleCardRow] {
        try await call("discoverable_circles", [:], viewer: viewer)
    }

    func detail(_ id: UUID, viewer: UserID) async throws -> CircleCardRow? {
        let rows: [CircleCardRow] = try await call("circle_detail", ["target_circle_id": .uuid(id)], viewer: viewer)
        return rows.first
    }

    private struct InviteRow: Decodable, Sendable {
        let code: String
    }

    func inviteCode(_ id: UUID, viewer: UserID) async throws -> String? {
        do {
            let api = try await rpc.database(viewer)
            let data = try await api.from("circle_invites").select("code").eq("circle_id", value: id.uuidString).execute().data
            try rpc.verify(viewer)
            return try Self.decoder().decode([InviteRow].self, from: data).first?.code
        } catch {
            throw Self.translate(error)
        }
    }

    func create(_ circle: CircleWrite, viewer: UserID) async throws {
        do {
            let api = try await rpc.database(viewer)
            _ = try await api.from("circles").insert(circle).execute()
            try rpc.verify(viewer)
        } catch {
            throw Self.translate(error)
        }
    }

    private struct IDRow: Decodable, Sendable {
        let id: UUID
    }

    func update(_ id: UUID, _ circle: CircleWrite, viewer: UserID) async throws -> Bool {
        do {
            let api = try await rpc.database(viewer)
            let data = try await api.from("circles").update(circle).eq("id", value: id.uuidString).select("id").execute().data
            try rpc.verify(viewer)
            return try !Self.decoder().decode([IDRow].self, from: data).isEmpty
        } catch {
            throw Self.translate(error)
        }
    }

    func members(_ id: UUID, viewer: UserID) async throws -> [CircleMemberRow] {
        try await call("circle_members_public", ["target_circle_id": .uuid(id)], viewer: viewer)
    }

    func redeem(code: String, viewer: UserID) async throws -> UUID? {
        try await call("redeem_circle_invite", ["invite_code": .string(code)], viewer: viewer, as: UUID?.self)
    }

    func join(_ id: UUID, viewer: UserID) async throws {
        try await run("join_public_circle", ["target_circle_id": .uuid(id)], viewer: viewer)
    }

    func requestToJoin(_ id: UUID, viewer: UserID) async throws {
        try await run("request_to_join_circle", ["target_circle_id": .uuid(id)], viewer: viewer)
    }

    func pendingRequests(_ id: UUID, viewer: UserID) async throws -> [CircleRequestRow] {
        try await call("pending_circle_requests", ["target_circle_id": .uuid(id)], viewer: viewer)
    }

    func resolve(_ id: UUID, applicant: UUID, approve: Bool, viewer: UserID) async throws {
        try await run(
            "resolve_circle_request",
            ["target_circle_id": .uuid(id), "applicant": .uuid(applicant), "approve": .bool(approve)],
            viewer: viewer
        )
    }

    func leave(_ id: UUID, viewer: UserID) async throws {
        try await run("leave_circle", ["target_circle_id": .uuid(id)], viewer: viewer)
    }

    func remove(_ id: UUID, member: UUID, viewer: UserID) async throws {
        try await run("remove_circle_member", ["target_circle_id": .uuid(id), "member": .uuid(member)], viewer: viewer)
    }

    func transfer(_ id: UUID, to newOwner: UUID, viewer: UserID) async throws {
        try await run("transfer_circle_ownership", ["target_circle_id": .uuid(id), "new_owner": .uuid(newOwner)], viewer: viewer)
    }

    func regenerateInvite(_ id: UUID, viewer: UserID) async throws -> String {
        try await call("regenerate_circle_invite", ["target_circle_id": .uuid(id)], viewer: viewer)
    }

    func adopt(_ circle: CircleWrite, createdAt: Date, viewer: UserID) async throws -> String {
        try await call("adopt_local_circle", Self.adoptParameters(circle, createdAt: createdAt), viewer: viewer)
    }

    /// Every parameter is sent, null when empty (PostgREST picks the function by the keys it receives).
    static func adoptParameters(_ circle: CircleWrite, createdAt: Date) -> [String: RPCValue] {
        [
            "circle_id": .uuid(circle.id),
            "circle_name": .string(circle.name),
            "circle_visibility": .text(circle.visibility),
            "circle_tagline": .text(circle.tagline),
            "circle_about": .text(circle.about),
            "circle_rules": .text(circle.rules),
            "circle_member_limit": circle.memberLimit.map(RPCValue.integer) ?? .null,
            "circle_categories": .strings(circle.focusCategories ?? []),
            "circle_theme_id": .text(circle.themeId),
            "circle_leaderboard": circle.leaderboardEnabled.map(RPCValue.bool) ?? .null,
            "circle_created_at": .instant(createdAt),
        ]
    }
}
