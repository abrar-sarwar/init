import Foundation
import InItConfiguration
import InItCore
import os
import Supabase

/// Circles on Supabase (migration 0029): the circle, its members, requests and invite code live on the server, so two
/// accounts on two phones share one circle. The server decides everything (membership, role, member limit, blocked pairs,
/// who may read a code); this type only asks, maps the answer and keeps a read-through copy on the device so the lists
/// still open offline (last known, never authoritative; writes need a connection).
///
/// Known limits, by design (docs/adr/0029-shared-circles.md): a circle's photo stays on the device (the picture is sent as the default
/// emblem), circle chat is still device-local, an admin may edit only name, description and picture (owner-only fields stay
/// owner-only), and an admin removes plain members only.
public actor SupabaseCircleRepository: CircleManaging, CircleMembershipObserving {
    private static let logger = Logger(subsystem: "app.init", category: "circles")

    private let server: any CircleServing
    private let snapshots: any CircleSnapshotStoring
    private let currentViewer: @Sendable () -> UserID?
    private let localCircles: (@Sendable (UserID) async -> [Circle])?
    private let pollInterval: Duration

    private var memory: [UserID: CircleSnapshot] = [:]
    private var adoptionAttempted: Set<UserID> = []

    /// - Parameters:
    ///   - snapshots: the offline copy.
    ///   - localCircles: circles this person made on this device before circles synced; the ones they own are uploaded once
    ///     (same ids, through `adopt_local_circle`) and never again. Nothing is deleted locally.
    ///   - pollInterval: how often an open circle screen re-checks membership (doubling after failures, up to 8x).
    public init(
        client: SupabaseClient,
        configuration: SupabaseConfiguration,
        snapshots: any CircleSnapshotStoring,
        localCircles: (@Sendable (UserID) async -> [Circle])? = nil,
        pollInterval: Duration = .seconds(20)
    ) {
        self.init(
            server: PostgrestCircleServer(client: client, configuration: configuration),
            snapshots: snapshots,
            currentViewer: { client.auth.currentUser.map { UserID($0.id) } },
            localCircles: localCircles,
            pollInterval: pollInterval
        )
    }

    init(
        server: any CircleServing,
        snapshots: any CircleSnapshotStoring,
        currentViewer: @escaping @Sendable () -> UserID?,
        localCircles: (@Sendable (UserID) async -> [Circle])? = nil,
        pollInterval: Duration = .seconds(20)
    ) {
        self.server = server
        self.snapshots = snapshots
        self.currentViewer = currentViewer
        self.localCircles = localCircles
        self.pollInterval = pollInterval
    }

    /// Forgets the in-memory copy, so a wiped account's circles are not written back by the next change.
    public func discardCache() {
        memory = [:]
        adoptionAttempted = []
    }

    // MARK: Mapping

    static func visibility(_ server: String) -> CircleVisibility {
        switch server {
        case "public": .public
        case "request_only": .requestOnly
        case "invite_only": .inviteOnly
        default: .private
        }
    }

    static func serverValue(_ visibility: CircleVisibility) -> String {
        switch visibility {
        case .public: "public"
        case .requestOnly: "request_only"
        case .inviteOnly: "invite_only"
        case .private: "private"
        }
    }

    static func circle(from row: CircleCardRow) -> Circle {
        var circle = Circle(
            id: CircleID(row.id),
            name: row.name,
            tagline: row.tagline,
            about: row.about,
            rules: row.rules,
            visibility: visibility(row.visibility),
            ownerID: UserID(row.ownerId),
            memberCount: row.memberCount,
            memberLimit: row.memberLimit,
            focusCategories: row.focusCategories.compactMap { GoalCategory(rawValue: SupabaseRPC.camel($0)) },
            messageOfTheDay: row.messageOfTheDay,
            themeID: row.themeId,
            inviteCode: "", // codes never travel in a card; `inviteCode(for:requestedBy:)` reads them for members
            isOfficial: row.isOfficial,
            leaderboardEnabled: row.leaderboardEnabled,
            createdAt: row.createdAt,
            identity: identity(from: row)
        )
        circle.podStyleID = row.podStyleId
        circle.podDecorationID = row.podDecorationId
        return circle
    }

    private static func identity(from row: CircleCardRow) -> CircleIdentity {
        let kind = CircleIdentityKind(rawValue: row.identityKind) ?? .default
        return CircleIdentity(
            kind: kind,
            imageStoragePath: row.avatarPath,
            emblemID: row.emblemId,
            backgroundColorID: row.backgroundColorId,
            foregroundColorID: row.foregroundColorId,
            patternID: row.patternId,
            initials: row.initials
        ).normalized
    }

    private static func role(_ value: String?) -> CircleMembershipRole? {
        value.flatMap(CircleMembershipRole.init(rawValue:))
    }

    /// Ids the 0003 and 0029 constraints accept; anything else is not sent rather than failing the whole save.
    private static func safeID(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.count <= 32,
              value.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_") }) else { return nil }
        return value
    }

    private static func trimmed(_ value: String?, _ limit: Int) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return String(value.prefix(limit))
    }

    static func write(_ circle: Circle, ownerFields: Bool, forCreation: Bool) -> CircleWrite {
        let identity = (circle.identity ?? .default).normalized
        // A photo needs the avatar upload path of 0015, which this build does not drive: send the default emblem instead.
        let sendsImage = identity.kind == .image && identity.imageStoragePath != nil
        let kind = identity.kind == .image && !sendsImage ? CircleIdentityKind.default : identity.kind
        return CircleWrite(
            id: forCreation ? circle.id.rawValue : nil,
            ownerId: forCreation ? circle.ownerID.rawValue : nil,
            name: circle.name,
            tagline: trimmed(circle.tagline, 160),
            about: trimmed(circle.about, 2000),
            rules: trimmed(circle.rules, 2000),
            visibility: serverValue(circle.visibility),
            memberLimit: circle.memberLimit,
            focusCategories: circle.focusCategories.map { SupabaseRPC.snake($0.rawValue) },
            messageOfTheDay: trimmed(circle.messageOfTheDay, 500),
            themeId: safeID(circle.themeID),
            podStyleId: safeID(circle.podStyleID),
            leaderboardEnabled: circle.leaderboardEnabled,
            identityKind: kind.rawValue,
            avatarPath: sendsImage ? identity.imageStoragePath : nil,
            emblemId: identity.emblemID,
            backgroundColorId: identity.backgroundColorID,
            foregroundColorId: identity.foregroundColorID,
            patternId: identity.patternID,
            initials: identity.initials.flatMap { $0.isEmpty ? nil : String($0.prefix(3)) },
            ownerFields: ownerFields
        )
    }

    // MARK: Errors

    private static func isOffline(_ error: any Error) -> Bool {
        error is URLError
    }

    /// The server's raised messages and SQLSTATEs (0029) as the errors the screens already know.
    static func mapped(_ error: any Error) -> any Error {
        if error is CancellationError || error is CircleError || error is RepositoryError {
            return error
        }
        if let error = error as? CircleServerError {
            switch error.message {
            case "circle_full": return CircleError.full
            case "owner_cannot_leave": return CircleError.ownerCannotLeave
            case "limit_below_members": return CircleError.limitBelowMembers
            case "no_such_request": return CircleError.noSuchRequest
            case "rate_limited": return CircleError.tooManyAttempts
            case "not_allowed", "too_many_circles": return CircleError.notAllowed
            case "no_such_circle": return RepositoryError.notFound
            default: break
            }
            switch error.code {
            case "42501", "23505", "23514", "23503": return CircleError.notAllowed
            case "P0002": return RepositoryError.notFound
            case "28000": return RepositoryError.unauthorized
            default: return RepositoryError.unavailable(reason: "The circle service refused the request (\(error.code ?? "unknown")).")
            }
        }
        if error is URLError {
            return RepositoryError.unavailable(reason: "No connection. Circles open from what this device last saw.")
        }
        return error
    }

    // MARK: Snapshot

    private func snapshot(_ viewer: UserID) async -> CircleSnapshot {
        if let held = memory[viewer] {
            return held
        }
        let loaded = await snapshots.load(viewer: viewer)
        if let held = memory[viewer] {
            return held
        }
        memory[viewer] = loaded
        return loaded
    }

    private func commit(_ viewer: UserID, _ change: (inout CircleSnapshot) -> Void) async {
        var value = await snapshot(viewer)
        change(&value)
        memory[viewer] = value
        await snapshots.save(value, viewer: viewer)
    }

    private func viewer() throws -> UserID {
        guard let viewer = currentViewer() else { throw RepositoryError.unauthorized }
        return viewer
    }

    // MARK: CircleRepository

    public func circles(containing userID: UserID) async throws -> [Circle] {
        await adoptLocalCirclesOnce(userID)
        do {
            let rows = try await server.myCircles(viewer: userID)
            let circles = rows.map(Self.circle(from:)).sorted { $0.createdAt < $1.createdAt }
            await commit(userID) { value in
                value.mine = circles
                value.roles = Dictionary(uniqueKeysWithValues: rows.compactMap { row in
                    Self.role(row.myRole).map { (row.id.uuidString, $0) }
                })
                value.requested = Set(rows.filter(\.myRequestPending).map(\.id.uuidString))
            }
            return circles
        } catch {
            if Self.isOffline(error) {
                return await snapshot(userID).mine
            }
            throw Self.mapped(error)
        }
    }

    public func discoverableCircles() async throws -> [Circle] {
        let me = try viewer()
        do {
            let circles = try await server.discoverable(viewer: me).map(Self.circle(from:))
            await commit(me) { $0.discoverable = circles }
            return circles
        } catch {
            if Self.isOffline(error) {
                return await snapshot(me).discoverable
            }
            throw Self.mapped(error)
        }
    }

    // MARK: CircleManaging

    public func circle(id: CircleID) async throws -> Circle {
        let me = try viewer()
        do {
            guard let row = try await server.detail(id.rawValue, viewer: me) else { throw RepositoryError.notFound }
            let circle = Self.circle(from: row)
            await commit(me) { value in
                if let index = value.mine.firstIndex(where: { $0.id == id }) {
                    value.mine[index] = circle
                }
                if let index = value.discoverable.firstIndex(where: { $0.id == id }) {
                    value.discoverable[index] = circle
                }
                if let role = Self.role(row.myRole) {
                    value.roles[id.description] = role
                } else {
                    value.roles[id.description] = nil
                }
                if row.myRequestPending {
                    value.requested.insert(id.description)
                } else {
                    value.requested.remove(id.description)
                }
            }
            return circle
        } catch {
            if Self.isOffline(error) {
                let value = await snapshot(me)
                if let cached = value.mine.first(where: { $0.id == id }) ?? value.discoverable.first(where: { $0.id == id }) {
                    return cached
                }
            }
            throw Self.mapped(error)
        }
    }

    public func inviteCode(for circleID: CircleID, requestedBy userID: UserID) async -> String? {
        do {
            let code = try await server.inviteCode(circleID.rawValue, viewer: userID)
            await commit(userID) { $0.inviteCodes[circleID.description] = code }
            return code
        } catch {
            if Self.isOffline(error) {
                return await snapshot(userID).inviteCodes[circleID.description]
            }
            return nil
        }
    }

    /// A new code for a circle you own or administer; the old one stops working at once.
    public func regenerateInviteCode(for circleID: CircleID, by actor: UserID) async throws -> String {
        do {
            let code = try await server.regenerateInvite(circleID.rawValue, viewer: actor)
            await commit(actor) { $0.inviteCodes[circleID.description] = code }
            return code
        } catch {
            throw Self.mapped(error)
        }
    }

    public func create(_ circle: Circle, ownerID: UserID) async throws {
        guard circle.ownerID == ownerID else { throw CircleError.notAllowed }
        do {
            try await server.create(Self.write(circle, ownerFields: true, forCreation: true), viewer: ownerID)
        } catch {
            throw Self.mapped(error)
        }
        var created = circle
        created.inviteCode = ""
        created.memberCount = 1
        created.isOfficial = false
        await commit(ownerID) { value in
            value.mine.removeAll { $0.id == created.id }
            value.mine.append(created)
            value.roles[created.id.description] = .owner
        }
    }

    public func update(_ circle: Circle, by actor: UserID) async throws {
        let role: CircleMembershipRole
        do {
            guard let row = try await server.detail(circle.id.rawValue, viewer: actor) else { throw RepositoryError.notFound }
            guard let found = Self.role(row.myRole), found != .member else { throw CircleError.notAllowed }
            role = found
        } catch {
            throw Self.mapped(error)
        }
        do {
            let changed = try await server.update(
                circle.id.rawValue,
                Self.write(circle, ownerFields: role == .owner, forCreation: false),
                viewer: actor
            )
            guard changed else { throw CircleError.notAllowed }
        } catch {
            throw Self.mapped(error)
        }
        await commit(actor) { value in
            if let index = value.mine.firstIndex(where: { $0.id == circle.id }) {
                var kept = circle
                kept.memberCount = value.mine[index].memberCount
                kept.inviteCode = ""
                kept.isOfficial = value.mine[index].isOfficial
                if role != .owner {
                    // What an admin may not change stays as the server has it.
                    let before = value.mine[index]
                    kept.visibility = before.visibility
                    kept.memberLimit = before.memberLimit
                }
                value.mine[index] = kept
            }
        }
    }

    public func membership(of userID: UserID, in circleID: CircleID) async -> CircleMembershipStatus {
        do {
            return try await fetchMembership(of: userID, in: circleID)
        } catch {
            let me = currentViewer() ?? userID
            let value = await snapshot(me)
            if userID == me {
                if let role = value.roles[circleID.description] {
                    return .member(role)
                }
                return value.requested.contains(circleID.description) ? .requested : .notMember
            }
            if let entry = value.members[circleID.description]?.first(where: { $0.userID == userID }) {
                return .member(entry.role)
            }
            return .notMember
        }
    }

    private func fetchMembership(of userID: UserID, in circleID: CircleID) async throws -> CircleMembershipStatus {
        let me = try viewer()
        if userID == me {
            guard let row = try await server.detail(circleID.rawValue, viewer: me) else { return .notMember }
            if let role = Self.role(row.myRole) {
                return .member(role)
            }
            return row.myRequestPending ? .requested : .notMember
        }
        let rows = try await server.members(circleID.rawValue, viewer: me)
        if let row = rows.first(where: { $0.userId == userID.rawValue }), let role = Self.role(row.memberRole) {
            return .member(role)
        }
        return .notMember
    }

    public func members(of circleID: CircleID) async -> [UserID] {
        guard let me = currentViewer() else { return [] }
        do {
            let rows = try await server.members(circleID.rawValue, viewer: me)
            let entries = rows.compactMap { row in
                Self.role(row.memberRole).map { CircleMemberEntry(userID: UserID(row.userId), role: $0) }
            }
            await commit(me) { $0.members[circleID.description] = entries }
            return entries.map(\.userID)
        } catch {
            if Self.isOffline(error) {
                return await snapshot(me).members[circleID.description]?.map(\.userID) ?? []
            }
            return []
        }
    }

    public func join(circleID: CircleID, userID: UserID) async throws {
        do {
            try await server.join(circleID.rawValue, viewer: userID)
        } catch {
            throw Self.mapped(error)
        }
    }

    public func requestToJoin(circleID: CircleID, userID: UserID) async throws {
        do {
            try await server.requestToJoin(circleID.rawValue, viewer: userID)
        } catch {
            throw Self.mapped(error)
        }
        await commit(userID) { $0.requested.insert(circleID.description) }
    }

    public func pendingRequests(for circleID: CircleID, requestedBy actor: UserID) async -> [UserID] {
        guard let rows = try? await server.pendingRequests(circleID.rawValue, viewer: actor) else { return [] }
        return rows.map { UserID($0.userId) }
    }

    public func resolveRequest(circleID: CircleID, userID: UserID, approve: Bool, by actor: UserID) async throws {
        do {
            try await server.resolve(circleID.rawValue, applicant: userID.rawValue, approve: approve, viewer: actor)
        } catch {
            throw Self.mapped(error)
        }
    }

    public func redeemInvite(code: String, userID: UserID) async throws -> Circle {
        let id: UUID?
        do {
            id = try await server.redeem(code: code.trimmingCharacters(in: .whitespacesAndNewlines), viewer: userID)
        } catch {
            throw Self.mapped(error)
        }
        guard let id else { throw CircleError.invalidCode }
        return try await circle(id: CircleID(id))
    }

    public func leave(circleID: CircleID, userID: UserID) async throws {
        do {
            try await server.leave(circleID.rawValue, viewer: userID)
        } catch {
            throw Self.mapped(error)
        }
        await commit(userID) { value in
            value.mine.removeAll { $0.id == circleID }
            value.roles[circleID.description] = nil
            value.members[circleID.description] = nil
            value.inviteCodes[circleID.description] = nil
        }
    }

    public func removeMember(circleID: CircleID, userID: UserID, by actor: UserID) async throws {
        do {
            try await server.remove(circleID.rawValue, member: userID.rawValue, viewer: actor)
        } catch {
            throw Self.mapped(error)
        }
        await commit(actor) { value in
            value.members[circleID.description]?.removeAll { $0.userID == userID }
        }
    }

    public func transferOwnership(circleID: CircleID, to newOwner: UserID, by actor: UserID) async throws {
        do {
            try await server.transfer(circleID.rawValue, to: newOwner.rawValue, viewer: actor)
        } catch {
            throw Self.mapped(error)
        }
        await commit(actor) { value in
            value.roles[circleID.description] = .admin
            if let index = value.mine.firstIndex(where: { $0.id == circleID }) {
                value.mine[index].ownerID = newOwner
            }
        }
    }

    // MARK: Device-local circles

    /// Uploads, once per launch and never twice for a circle, the circles this person made on this device before circles
    /// synced. Same ids, so nothing is duplicated and nothing local is deleted. Failures (offline) are retried next launch.
    private func adoptLocalCirclesOnce(_ userID: UserID) async {
        guard let localCircles, !adoptionAttempted.contains(userID) else { return }
        adoptionAttempted.insert(userID)
        let held = await snapshot(userID).adopted
        let owned = await localCircles(userID).filter { $0.ownerID == userID && !held.contains($0.id.description) }
        var done: Set<String> = []
        for circle in owned.prefix(50) {
            do {
                let write = Self.write(circle, ownerFields: true, forCreation: true)
                _ = try await server.adopt(write, createdAt: circle.createdAt, viewer: userID)
                done.insert(circle.id.description)
            } catch let error as CircleServerError {
                // Refused for good (an id someone else owns, a cap): do not ask again.
                Self.logger.error("adopt refused: \(error.message, privacy: .public)")
                done.insert(circle.id.description)
            } catch {
                adoptionAttempted.remove(userID) // offline: try again on the next read
                break
            }
        }
        if !done.isEmpty {
            await commit(userID) { $0.adopted.formUnion(done) }
        }
    }

    // MARK: CircleMembershipObserving

    /// Re-checks membership every `pollInterval` while the stream is being read (doubling after a failed check, up to 8x,
    /// and starting over after a good one). The task ends with the stream. The server enforces access; this only reports.
    public func membershipChanges(of userID: UserID, in circleID: CircleID) async -> AsyncStream<CircleMembershipStatus> {
        let (stream, continuation) = AsyncStream<CircleMembershipStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let base = pollInterval
        let task = Task { [weak self] in
            var last: CircleMembershipStatus?
            var wait = base
            while !Task.isCancelled {
                guard let self else { break }
                if let status = try? await fetchMembership(of: userID, in: circleID) {
                    wait = base
                    if status != last {
                        last = status
                        continuation.yield(status)
                    }
                } else {
                    wait = min(wait * 2, base * 8)
                }
                try? await Task.sleep(for: wait)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }
}
