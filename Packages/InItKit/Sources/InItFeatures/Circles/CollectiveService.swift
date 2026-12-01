import Foundation
import InItCore

/// Shared circle goals as the screens need them: who is taking part, how far the circle is this
/// week, and what the garden has grown into. Today and the circle page both read from here, so a
/// check-in moves one number, not two.
///
/// Only members see inside a circle. For anyone else every call here returns nothing.
public struct CollectiveService: Sendable {
    public enum Failure: Error, Sendable, Hashable, LocalizedError {
        case notAMember
        case notAllowed
        case ineligible(CollectivePolicy.Ineligibility)
        case needsTitle

        public var errorDescription: String? {
            switch self {
            case .notAMember: "Join the circle to take part in its shared goals."
            case .notAllowed: "Only the circle's owner and admins can change its shared goals."
            case let .ineligible(reason): reason.explanation
            case .needsTitle: "Give the shared goal a name."
            }
        }
    }

    /// One shared goal with this week's collective progress.
    public struct SharedGoal: Identifiable, Sendable, Hashable {
        public let goal: CircleGoal
        public let progress: CollectiveProgress
        /// The viewer's own commitments linked to it.
        public let mine: [Goal]

        public var id: CircleGoalID {
            goal.id
        }
    }

    public struct CircleState: Sendable, Hashable {
        public let circleID: CircleID
        public let sharedGoals: [SharedGoal]
        public let growth: CircleGrowth
        /// Milestones the viewer has not been shown yet, so the circle page can mark each one once.
        public let newMilestones: [CircleMilestone]
        public let canManage: Bool
        /// People whose individual rows the viewer should not see (blocked either way). They still
        /// count in the circle's totals, which are the same for every member.
        public let hidden: Set<UserID>

        /// Every (member, shared goal) pair this week, as one fraction. `nil` when nobody takes part.
        public var weekFraction: Double? {
            CollectiveEngine.combined(sharedGoals.map(\.progress)).fraction
        }

        public var participantCount: Int {
            Set(sharedGoals.flatMap { $0.progress.contributions.map(\.ownerID) }).count
        }

        /// The viewer's own completion across the shared goals they take part in.
        public func fraction(of user: UserID) -> Double? {
            let mine = sharedGoals.compactMap { $0.progress.contribution(of: user)?.fraction }
            return mine.isEmpty ? nil : mine.reduce(0, +) / Double(mine.count)
        }
    }

    /// What Today shows for one shared goal the viewer takes part in.
    public struct Contribution: Identifiable, Sendable, Hashable {
        public let circle: InItCore.Circle
        public let sharedGoal: CircleGoal
        public let commitments: [Goal]
        /// The viewer's completion this week, 0...1.
        public let mine: Double
        public let circleFraction: Double?
        public let participantCount: Int
        public let stage: CircleGrowthStage

        public var id: CircleGoalID {
            sharedGoal.id
        }
    }

    /// A commitment the viewer could link, and why not when it can't be.
    public struct Candidate: Identifiable, Sendable, Hashable {
        public let goal: Goal
        public let ineligibility: CollectivePolicy.Ineligibility?
        public let isLinked: Bool

        public var id: GoalID {
            goal.id
        }
    }

    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var me: UserID {
        dependencies.currentUserID
    }

    private var engine: CollectiveEngine {
        CollectiveEngine(progression: dependencies.engine)
    }

    private func role(in circle: CircleID) async -> CircleMembershipRole? {
        guard let manager = dependencies.circleManager,
              case let .member(role) = await manager.membership(of: me, in: circle) else { return nil }
        return role
    }

    // MARK: Reading

    /// How many finished weeks back the garden catches up on, in case nobody opened the app over
    /// a week's end. What was earned then is still earned.
    static let catchUpWeeks = 4

    /// `nil` unless the viewer is a member.
    /// - Parameter acknowledging: the viewer is looking at the circle itself, so the milestones
    ///   returned as new are now seen. Today reads the same state without using them up.
    public func state(for circle: InItCore.Circle, acknowledging: Bool = true) async -> CircleState? {
        guard let manager = dependencies.circleManager, let role = await role(in: circle.id) else { return nil }
        let now = dependencies.dateProvider.now()
        let members = await Set(manager.members(of: circle.id))
        let sharedGoals = await dependencies.collective.circleGoals(in: circle.id).filter(\.isActive).sorted { $0.createdAt < $1.createdAt }
        let shares = await dependencies.collective.shares(in: circle.id).filter(\.isActive)

        // Each owner's goals are read once, and only for owners who linked something.
        var goalsByOwner: [UserID: [Goal]] = [:]
        for owner in Set(shares.map(\.ownerID)) where members.contains(owner) {
            goalsByOwner[owner] = await (try? dependencies.goals.goals(ownedBy: owner)) ?? []
        }
        var inputs: [CollectiveEngine.Input] = []
        for share in shares {
            guard let goal = goalsByOwner[share.ownerID]?.first(where: { $0.id == share.goalID }) else { continue }
            let entries = await ((try? dependencies.goals.entries(for: goal.id)) ?? []).filter(\.isShareable)
            inputs.append(CollectiveEngine.Input(share: share, goal: goal, entries: entries))
        }

        var growth = await dependencies.collective.growth(for: circle.id)
        var result: [SharedGoal] = []
        let thisWeek = engine.week(containing: now)
        for sharedGoal in sharedGoals {
            // Weeks that ended while nobody was looking, oldest first, then this one.
            for back in stride(from: Self.catchUpWeeks, through: 1, by: -1) {
                let lastMoment = thisWeek.start.addingTimeInterval(-1 - Double(back - 1) * 7 * 86_400)
                growth.absorb(engine.progress(for: sharedGoal, inputs: inputs, members: members, asOf: lastMoment), at: now)
            }
            let progress = engine.progress(for: sharedGoal, inputs: inputs, members: members, asOf: now)
            growth.absorb(progress, at: now)
            let mine = inputs.filter { $0.share.circleGoalID == sharedGoal.id && $0.share.ownerID == me }.map(\.goal)
            result.append(SharedGoal(goal: sharedGoal, progress: progress, mine: mine))
        }
        await dependencies.collective.saveGrowth(growth, for: circle.id)

        // Someone arriving for the first time is not walked through the circle's whole history.
        let total = growth.milestones.count
        let seen = await dependencies.collective.seenMilestones(in: circle.id, by: me)
        let fresh = Array(growth.milestones.dropFirst(min(seen ?? total, total)))
        if acknowledging || seen == nil {
            await dependencies.collective.setSeenMilestones(acknowledging ? total : (seen ?? total), in: circle.id, by: me)
        }
        return await CircleState(
            circleID: circle.id,
            sharedGoals: result,
            growth: growth,
            newMilestones: fresh,
            canManage: role == .owner || role == .admin,
            hidden: dependencies.blocks.hidden(from: me)
        )
    }

    /// The viewer's part in every shared goal across the circles they belong to, for Today.
    public func contributions() async -> [Contribution] {
        let circles = await (try? dependencies.circles.circles(containing: me)) ?? []
        var result: [Contribution] = []
        for circle in circles {
            guard let state = await state(for: circle, acknowledging: false) else { continue }
            for shared in state.sharedGoals {
                guard let mine = shared.progress.contribution(of: me) else { continue }
                result.append(Contribution(
                    circle: circle,
                    sharedGoal: shared.goal,
                    commitments: shared.mine,
                    mine: mine.fraction,
                    circleFraction: shared.progress.fraction,
                    participantCount: shared.progress.participantCount,
                    stage: state.growth.stage
                ))
            }
        }
        return result
    }

    /// The viewer's commitments, each marked linked, linkable or not (with the reason).
    public func candidates(for sharedGoal: CircleGoal) async -> [Candidate] {
        guard await role(in: sharedGoal.circleID) != nil else { return [] }
        let goals = await (try? dependencies.goals.goals(ownedBy: me)) ?? []
        let linked = await Set(dependencies.collective.shares(in: sharedGoal.circleID)
            .filter { $0.isActive && $0.circleGoalID == sharedGoal.id && $0.ownerID == me }.map(\.goalID))
        return goals.filter { !$0.isArchived }.map { goal in
            Candidate(goal: goal, ineligibility: CollectivePolicy.ineligibility(of: goal, for: me), isLinked: linked.contains(goal.id))
        }
        .sorted { ($0.ineligibility == nil ? 0 : 1, $0.goal.title) < ($1.ineligibility == nil ? 0 : 1, $1.goal.title) }
    }

    // MARK: Changing

    @discardableResult
    public func createSharedGoal(
        title: String,
        detail: String? = nil,
        category: GoalCategory? = nil,
        in circle: CircleID
    ) async throws -> CircleGoal {
        guard let role = await role(in: circle) else { throw Failure.notAMember }
        guard role == .owner || role == .admin else { throw Failure.notAllowed }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.needsTitle }
        let note = detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let goal = CircleGoal(
            circleID: circle,
            title: String(trimmed.prefix(60)),
            detail: note?.isEmpty == false ? note : nil,
            category: category,
            createdBy: me,
            createdAt: dependencies.dateProvider.now()
        )
        await dependencies.collective.save(goal)
        return goal
    }

    /// Retires a shared goal. What the garden has already grown stays.
    public func archive(_ sharedGoal: CircleGoal) async throws {
        guard let role = await role(in: sharedGoal.circleID) else { throw Failure.notAMember }
        guard role == .owner || role == .admin else { throw Failure.notAllowed }
        var archived = sharedGoal
        archived.archivedAt = dependencies.dateProvider.now()
        await dependencies.collective.save(archived)
    }

    /// Counts one of the viewer's commitments toward a shared goal. Always the viewer's own choice.
    public func link(_ goal: Goal, to sharedGoal: CircleGoal) async throws {
        guard await role(in: sharedGoal.circleID) != nil else { throw Failure.notAMember }
        if let reason = CollectivePolicy.ineligibility(of: goal, for: me) {
            throw Failure.ineligible(reason)
        }
        await dependencies.collective.add(CommitmentShare(
            circleID: sharedGoal.circleID,
            circleGoalID: sharedGoal.id,
            goalID: goal.id,
            ownerID: me,
            sharedAt: dependencies.dateProvider.now()
        ))
    }

    public func unlink(_ goal: Goal, from sharedGoal: CircleGoal) async {
        guard goal.ownerID == me else { return }
        await dependencies.collective.endShare(goalID: goal.id, circleGoalID: sharedGoal.id, at: dependencies.dateProvider.now())
    }

    /// Called when the viewer leaves a circle: nothing of theirs keeps counting there.
    public func leftCircle(_ circle: CircleID) async {
        await dependencies.collective.endShares(ownedBy: me, in: circle, at: dependencies.dateProvider.now())
    }
}
