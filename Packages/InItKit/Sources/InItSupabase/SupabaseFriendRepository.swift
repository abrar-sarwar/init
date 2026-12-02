import Foundation
import InItConfiguration
import InItCore
import Supabase

public struct SupabaseFriendRepository: FriendRepository, FriendPresenceProviding {
    private let client: SupabaseClient
    private let configuration: SupabaseConfiguration

    public init(client: SupabaseClient, configuration: SupabaseConfiguration) {
        self.client = client
        self.configuration = configuration
    }

    public func search(handle: String, viewer: UserID) async throws -> [FriendProfile] {
        let api = try await database(viewer)
        let results: [FriendProfile] = try await api.rpc("search_friend_handles", params: ["prefix": handle.lowercased()]).execute().value
        try verify(viewer)
        return results
    }

    public func connections(viewer: UserID) async throws -> [FriendConnection] {
        let api = try await database(viewer)
        let results: [FriendConnection] = try await api.rpc("list_friend_connections").execute().value
        try verify(viewer)
        return results
    }

    public func apply(_ action: FriendshipAction, to person: UserID, viewer: UserID) async throws {
        let api = try await database(viewer)
        let changed: Bool = try await api.rpc("change_friendship", params: [
            "other": person.description,
            "action": action.rawValue,
        ]).execute().value
        try verify(viewer)
        guard changed else { throw RepositoryError.unauthorized }
    }

    public func presence(viewer: UserID) async throws -> [FriendPresenceUpdate] {
        let api = try await database(viewer)
        let result: [FriendPresenceUpdate] = try await api.rpc("list_friend_presence").execute().value
        try verify(viewer)
        return result
    }

    public func sharesPresence(viewer: UserID) async throws -> Bool {
        let api = try await database(viewer)
        let result: Bool = try await api.rpc("my_friend_presence_sharing").execute().value
        try verify(viewer)
        return result
    }

    public func setSharesPresence(_ shares: Bool, viewer: UserID) async throws {
        let api = try await database(viewer)
        let changed: Bool = try await api.rpc("set_friend_presence_sharing", params: ["enabled": shares]).execute().value
        try verify(viewer)
        guard changed else { throw RepositoryError.unauthorized }
    }

    /// Reports this device's status. Each installation reports separately, so a phone that goes
    /// offline doesn't hide an iPad that is still focusing (migration 0010).
    public func publishPresence(_ status: FriendPresence, viewer: UserID) async throws {
        let api = try await database(viewer)
        _ = try await api.rpc("publish_device_presence", params: [
            "new_status": status.rawValue,
            "device": PresenceDevice.identifier,
        ]).execute()
        try verify(viewer)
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

/// Forgets this installation's presence identifier when an account is deleted (a new one is made on next use).
public struct PresenceDeviceWiper: LocalDataWiping {
    public init() {}

    public func wipeLocalData(for _: UserID) async {
        PresenceDevice.forget()
    }
}

/// A random identifier for this installation, used only to keep its presence separate from the
/// person's other devices. Not derived from any hardware identifier; reinstalling makes a new one.
enum PresenceDevice {
    private static let key = "init.presence.device"

    static func forget() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    static var identifier: String {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: key), isValid(existing) {
            return existing
        }
        let made = UUID().uuidString
        defaults.set(made, forKey: key)
        return made
    }

    /// The same rule the server applies (`friend_presence_devices_device_format`).
    static func isValid(_ value: String) -> Bool {
        (8 ... 64).contains(value.count) && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}
