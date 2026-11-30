import Foundation

/// Who has blocked whom. Blocking is mutual in effect: once either person blocks the other,
/// neither sees the other's Milo, profile details or shared progress in places they both belong to.
public struct BlockBook: Sendable, Codable, Hashable {
    /// blocker → the people they blocked.
    public private(set) var blocks: [String: [UserID]] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case blocks
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        blocks = try c.decodeIfPresent([String: [UserID]].self, forKey: .blocks) ?? [:]
    }

    /// People `userID` chose to block.
    public func blocked(by userID: UserID) -> Set<UserID> {
        Set(blocks[userID.description] ?? [])
    }

    /// Everyone hidden from `userID`: people they blocked and people who blocked them.
    public func hidden(from userID: UserID) -> Set<UserID> {
        var result = blocked(by: userID)
        for (blocker, targets) in blocks where targets.contains(userID) {
            if let id = UUID(uuidString: blocker) {
                result.insert(UserID(id))
            }
        }
        return result
    }

    public mutating func setBlocked(_ isBlocked: Bool, user: UserID, by blocker: UserID) {
        guard user != blocker else { return }
        var list = blocks[blocker.description] ?? []
        list.removeAll { $0 == user }
        if isBlocked {
            list.append(user)
        }
        blocks[blocker.description] = list.isEmpty ? nil : list
    }
}

/// Block list storage. Local in development; with a backend the same rule is enforced by
/// row-level security so a blocked person's data is never sent at all.
public protocol BlockRepository: Sendable {
    /// Everyone who must be hidden from `userID`, in both directions.
    func hidden(from userID: UserID) async -> Set<UserID>
    func isBlocked(_ user: UserID, by blocker: UserID) async -> Bool
    func setBlocked(_ isBlocked: Bool, user: UserID, by blocker: UserID) async
}
