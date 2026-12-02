import Foundation

/// What one member contributes to a circle's pod: who they are and how their Milo looks.
/// Deliberately small. No goals, progress, location, health or conversation data ever travels
/// with an appearance.
public struct PodCandidate: Sendable, Hashable, Identifiable {
    public let userID: UserID
    public var displayName: String
    /// `nil` when the member never customised their Milo, or when their look could not be loaded.
    /// The pod then shows the default Milo for them.
    public var appearance: MiloAppearance?
    public var role: CircleMembershipRole
    /// The member chose not to show their Milo to others. They still count as a member.
    public var hidesMilo: Bool

    public var id: UserID {
        userID
    }

    public init(
        userID: UserID,
        displayName: String,
        appearance: MiloAppearance? = nil,
        role: CircleMembershipRole = .member,
        hidesMilo: Bool = false
    ) {
        self.userID = userID
        self.displayName = displayName
        self.appearance = appearance
        self.role = role
        self.hidesMilo = hidesMilo
    }
}

/// A member as they will be drawn.
public struct PodSeat: Sendable, Hashable, Identifiable {
    public let userID: UserID
    public let displayName: String
    public let appearance: MiloAppearance
    public let isViewer: Bool

    public var id: UserID {
        userID
    }
}

/// The contents of a pod for one viewer: who is drawn, in what order, and how many are counted
/// without being drawn.
public struct PodRoster: Sendable, Hashable {
    public enum Access: Sendable, Hashable {
        /// The viewer may see who is in the circle.
        case open
        /// The viewer is not allowed to see the members. The pod is drawn shut.
        case closed
    }

    public let access: Access
    public let seats: [PodSeat]
    /// Members who exist but are not drawn: beyond the visible limit, or with their Milo hidden.
    public let overflow: Int
    /// The circle's real size, for labels. Never a guess.
    public let memberCount: Int

    /// The most members whose looks are ever loaded for one pod. A pod draws a handful; a large
    /// community is counted from its size instead of loaded. The server enforces the same cap.
    public static let loadLimit = 24

    public static func closed(memberCount: Int) -> PodRoster {
        PodRoster(access: .closed, seats: [], overflow: 0, memberCount: max(0, memberCount))
    }

    /// Who may see into a circle's pod: its members, and nobody else.
    ///
    /// This follows the rule the rest of the app already keeps: discovery shows a circle's identity
    /// and size, and the roster is for members. It holds for every kind of circle, open ones
    /// included, so a member's Milo (which is recognisably theirs) is never shown to people outside
    /// the circle. Joining is what opens the pod.
    public static func access(visibility _: CircleVisibility, viewerIsMember: Bool) -> Access {
        viewerIsMember ? .open : .closed
    }

    /// Chooses and orders the Milos to draw.
    ///
    /// - Parameters:
    ///   - candidates: every member the caller was authorised to load, in joining order.
    ///   - viewer: the person looking at the pod.
    ///   - blocked: people the viewer has blocked or been blocked by. They are removed entirely,
    ///     from the drawing and from the visible count, so a block can't be worked around by
    ///     looking at a shared circle's pod.
    ///   - memberCount: the circle's stated size, when the caller knows more members exist than it
    ///     loaded (large communities). Defaults to the number of candidates.
    ///   - limit: how many Milos the pod has room to draw.
    public static func make(
        candidates: [PodCandidate],
        viewer: UserID,
        blocked: Set<UserID> = [],
        memberCount: Int? = nil,
        limit: Int,
        catalog: CosmeticCatalog = .standard
    ) -> PodRoster {
        var seen = Set<UserID>()
        let unique = candidates.filter { seen.insert($0.userID).inserted }
        let permitted = unique.filter { !blocked.contains($0.userID) || $0.userID == viewer }
        let removed = unique.count - permitted.count
        let total = max((memberCount ?? unique.count) - removed, permitted.count)
        let showable = permitted.filter { !$0.hidesMilo || $0.userID == viewer }

        // Who gets a seat when there isn't room for everyone: the viewer, then the people who run
        // the circle, then everyone else in joining order. Stable, so the pod doesn't reshuffle.
        let ranked = showable.enumerated().sorted { lhs, rhs in
            let l = priority(lhs.element, viewer: viewer), r = priority(rhs.element, viewer: viewer)
            return l == r ? lhs.offset < rhs.offset : l < r
        }
        let chosen = ranked.prefix(max(0, limit)).sorted { $0.offset < $1.offset }.map(\.element)

        // Seat the viewer in the middle of the row.
        var ordered = chosen.filter { $0.userID != viewer }
        if let me = chosen.first(where: { $0.userID == viewer }) {
            ordered.insert(me, at: ordered.count / 2)
        }
        let seats = ordered.map { candidate in
            PodSeat(
                userID: candidate.userID,
                displayName: candidate.displayName,
                appearance: catalog.portable(candidate.appearance),
                isViewer: candidate.userID == viewer
            )
        }
        return PodRoster(access: .open, seats: seats, overflow: max(0, total - seats.count), memberCount: total)
    }

    private static func priority(_ candidate: PodCandidate, viewer: UserID) -> Int {
        if candidate.userID == viewer {
            return 0
        }
        switch candidate.role {
        case .owner: return 1
        case .admin: return 2
        case .member: return 3
        }
    }
}

public extension CosmeticCatalog {
    /// Another person's look, made safe to draw on this device.
    ///
    /// Appearances travel as ids. An id this build doesn't know (a cosmetic added in a newer
    /// version, or one that was retired) falls back to that slot's default instead of failing, and a
    /// missing appearance is the default Milo. Ownership is *not* re-checked here: whether someone
    /// is allowed to wear a piece is enforced when they save it, on their side.
    func portable(_ appearance: MiloAppearance?) -> MiloAppearance {
        // Someone who never chose a look is Milo as he always was, leaf included: only a new account
        // starts bare, and it has a look saved when onboarding finishes.
        guard let appearance else { return MiloAppearance(headLeafID: FirstLeaf.reward.id) }
        var result = MiloAppearance()
        for slot in CosmeticSlot.allCases {
            let id = appearance[slot]
            result[slot] = item(slot, id) != nil ? id : slot.defaultID
        }
        return result
    }
}
