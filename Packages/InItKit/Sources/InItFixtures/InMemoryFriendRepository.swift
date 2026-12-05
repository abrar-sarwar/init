import InItCore

/// Shared by isolated preview accounts so accepting a request can be exercised with two viewers.
public actor InMemoryFriendRepository: FriendRepository {
    private struct Request {
        let from: UserID
        let to: UserID
        var accepted = false
    }

    private let people: [FriendProfile]
    private let blocks: (any BlockRepository)?
    private var requests: [Request] = []
    /// Sample people already friends with whoever is signed in, for developer previews and UI walkthroughs.
    private var friendsOfEveryone: Set<UserID>

    public init(people: [FriendProfile], blocks: (any BlockRepository)? = nil, friendsOfEveryone: Set<UserID> = []) {
        self.people = people
        self.blocks = blocks
        self.friendsOfEveryone = friendsOfEveryone
    }

    private func canSee(_ person: UserID, viewer: UserID) async -> Bool {
        guard person != viewer else { return false }
        if let blocks {
            if await blocks.isBlocked(person, by: viewer) {
                return false
            }
            if await blocks.isBlocked(viewer, by: person) {
                return false
            }
        }
        return true
    }

    public func search(handle: String, viewer: UserID) async throws -> [FriendProfile] {
        var matches: [FriendProfile] = []
        guard handle.count >= 3 else { return matches }
        for person in people.sorted(by: { $0.handle < $1.handle }) where person.handle.lowercased().hasPrefix(handle.lowercased()) {
            if await canSee(person.id, viewer: viewer) {
                matches.append(person)
            }
        }
        return Array(matches.prefix(20))
    }

    public func connections(viewer: UserID) async throws -> [FriendConnection] {
        var result: [FriendConnection] = []
        for request in requests where request.from == viewer || request.to == viewer {
            let peer = request.from == viewer ? request.to : request.from
            if let person = people.first(where: { $0.id == peer }), await canSee(peer, viewer: viewer) {
                result.append(FriendConnection(
                    person: person, status: request.accepted ? .friends : (request.from == viewer ? .outgoing : .incoming)
                ))
            }
        }
        for person in people where friendsOfEveryone.contains(person.id) && !result.contains(where: { $0.person.id == person.id }) {
            if await canSee(person.id, viewer: viewer) {
                result.append(FriendConnection(person: person, status: .friends))
            }
        }
        return result.sorted { $0.person.handle < $1.person.handle }
    }

    public func apply(_ action: FriendshipAction, to person: UserID, viewer: UserID) async throws {
        if action == .remove, friendsOfEveryone.contains(person),
           !requests.contains(where: { Set([$0.from, $0.to]) == Set([person, viewer]) }) {
            friendsOfEveryone.remove(person)
            return
        }
        guard people.contains(where: { $0.id == person }), people.contains(where: { $0.id == viewer }),
              await canSee(person, viewer: viewer) else { throw RepositoryError.unauthorized }
        let index = requests.firstIndex { Set([$0.from, $0.to]) == Set([person, viewer]) }
        switch action {
        case .request:
            if index == nil {
                requests.append(Request(from: viewer, to: person))
            }
        case .accept:
            guard let index, requests[index].to == viewer, !requests[index].accepted else { throw RepositoryError.unauthorized }
            requests[index].accepted = true
        case .decline:
            guard let index, requests[index].to == viewer, !requests[index].accepted else { throw RepositoryError.unauthorized }
            requests.remove(at: index)
        case .remove:
            guard let index, requests[index].accepted || requests[index].from == viewer else { throw RepositoryError.unauthorized }
            requests.remove(at: index)
        }
    }
}
