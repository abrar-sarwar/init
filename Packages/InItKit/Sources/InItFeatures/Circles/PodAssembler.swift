import Foundation
import InItCore
import InItDesignSystem

/// Builds the pod a viewer is allowed to see for a circle, from real membership.
///
/// This is the only place member looks are gathered for drawing. It asks the circle store who the
/// members are, loads their profiles, removes anyone blocked in either direction, respects a
/// member's choice to hide their Milo, and hands the rest to `PodRoster` to seat. Non-members get
/// a closed pod and no member data at all.
public struct PodAssembler: Sendable {
    /// What a screen needs to draw one circle's pod.
    public struct Pod: Sendable, Hashable {
        public let circleID: CircleID
        public let roster: PodRoster
        public let style: PodStyle
        /// The circle's seasonal decoration, if its admins chose one.
        public var decorationID: String?

        public var isClosed: Bool {
            roster.access == .closed
        }

        /// The seats as the renderer wants them.
        public func members(state: (PodSeat) -> MiloAnimationState = { _ in .happy }) -> [PodMember] {
            roster.members(state: state)
        }
    }

    /// The most profiles loaded for one pod. A pod draws at most eight; large communities are
    /// counted from the circle's own size instead of loading everyone.
    static let loadLimit = PodRoster.loadLimit

    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    /// - Parameter limit: how many Milos the caller has room to draw.
    public func pod(for circle: InItCore.Circle, limit: Int) async -> Pod {
        let style = PodStyle.resolve(id: circle.podStyleID, themeID: circle.themeID)
        guard let manager = dependencies.circleManager else {
            return Pod(
                circleID: circle.id,
                roster: .closed(memberCount: circle.memberCount),
                style: style,
                decorationID: circle.podDecorationID
            )
        }
        let viewer = dependencies.currentUserID
        let status = await manager.membership(of: viewer, in: circle.id)
        guard PodRoster.access(visibility: circle.visibility, viewerIsMember: status.isMember) == .open else {
            return Pod(
                circleID: circle.id,
                roster: .closed(memberCount: circle.memberCount),
                style: style,
                decorationID: circle.podDecorationID
            )
        }
        let roster = await roster(for: circle, manager: manager, limit: limit)
        return Pod(circleID: circle.id, roster: roster, style: style, decorationID: circle.podDecorationID)
    }

    private func roster(for circle: InItCore.Circle, manager: any CircleManaging, limit: Int) async -> PodRoster {
        let viewer = dependencies.currentUserID
        let ids = await manager.members(of: circle.id)
        // The viewer first, so their own Milo is always among the profiles loaded.
        let ordered = ids.filter { $0 == viewer } + ids.filter { $0 != viewer }
        let loaded = Array(ordered.prefix(Self.loadLimit))
        let profiles = await (try? dependencies.profiles.profiles(for: loaded)) ?? []
        let byID = Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let hidden = await dependencies.blocks.hidden(from: viewer)
        // Keep joining order for seating.
        let candidates: [PodCandidate] = ids.compactMap { id in
            guard let profile = byID[id] else { return nil }
            return PodCandidate(
                userID: id,
                displayName: profile.displayName,
                appearance: profile.miloAppearance,
                role: id == circle.ownerID ? .owner : .member,
                hidesMilo: !profile.sharesMilo
            )
        }
        return PodRoster.make(
            candidates: candidates,
            viewer: viewer,
            blocked: hidden,
            // Seeded communities state a size larger than the members stored on this device.
            memberCount: max(circle.memberCount, ids.count),
            limit: limit,
            catalog: dependencies.cosmetics
        )
    }
}

public extension PodRoster {
    /// The seats as the renderer wants them. One mapping for every pod in the app.
    func members(state: (PodSeat) -> MiloAnimationState = { _ in .happy }) -> [PodMember] {
        seats.map { seat in
            PodMember(
                id: seat.userID.description,
                name: seat.displayName,
                style: MiloStyle(seat.appearance),
                isViewer: seat.isViewer,
                state: state(seat)
            )
        }
    }
}
