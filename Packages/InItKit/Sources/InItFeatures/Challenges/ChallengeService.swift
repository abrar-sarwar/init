import Foundation
import InItCore

/// Human text for challenge numbers. One place, so cards, detail and share text agree.
public enum ChallengeFormatter {
    public static func amount(_ value: Double, measure: ChallengeMeasure) -> String {
        switch measure {
        case .duration:
            let hours = value / 3600
            return hours >= 1
                ? "\(hours.formatted(.number.precision(.fractionLength(0 ... 1)))) h"
                : "\(Int((value / 60).rounded())) min"
        case let .count(unit), let .sessions(unit):
            return "\(value.formatted(.number.precision(.fractionLength(0 ... 1)))) \(unit)"
        case .commitment:
            return "\(Int((value * 100).rounded()))%"
        }
    }

    public static func goalLine(_ challenge: Challenge) -> String {
        switch (challenge.kind, challenge.measure) {
        case (_, .commitment):
            challenge.kind == .competitive ? "Ranked on keeping your own commitments" : "Everyone keeps their own commitments"
        case (.collective, _): "\(amount(challenge.target, measure: challenge.measure)) together"
        case (.competitive, _): "Up to \(amount(challenge.target, measure: challenge.measure)) each"
        case (.parallel, _): "Side by side"
        }
    }

    public static func timeLine(_ challenge: Challenge, now: Date, calendar: Calendar) -> String {
        func days(_ from: Date, _ to: Date) -> Int {
            max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0)
        }
        if !challenge.hasStarted(now) {
            let count = days(now, challenge.startDate)
            return count == 0 ? "Starts today" : "Starts in \(count) \(count == 1 ? "day" : "days")"
        }
        if challenge.hasEnded(now) {
            return "Ended \(challenge.endDate.formatted(date: .abbreviated, time: .omitted))"
        }
        let count = days(now, challenge.endDate)
        return count == 0 ? "Ends today" : "\(count) \(count == 1 ? "day" : "days") left"
    }
}

/// Loads challenges with everything needed to show them, and performs joins. Shared by the challenge
/// screens, Today, achievements and sponsored campaigns so they can never disagree about progress.
public struct ChallengeService: Sendable {
    public struct Detail: Sendable {
        public let challenge: Challenge
        public let circle: InItCore.Circle?
        public let participants: [ChallengeParticipant]
        public let progress: ChallengeProgress
        public let profiles: [UserID: UserProfile]
        public let isParticipant: Bool
        /// The viewer belongs to the circle this challenge runs in.
        public let isCircleMember: Bool
        public let canManage: Bool
        /// Places gained since the previous day's board.
        public let rankChanges: [UserID: Int]
        /// The viewer's goals that could count here.
        public let eligibleGoals: [Goal]
        public let history: [LeaderboardSnapshot]
        /// The board as it was sealed when the challenge ended. Shown instead of live standings, so
        /// the result can't drift afterwards.
        public let finalRows: [LeaderboardSnapshot.Row]?

        public var ownStanding: ChallengeStanding?

        /// Whether the viewer may see who is taking part: names, looks, standings and activity.
        /// The same rule as a circle's pod (ADR 0010).
        public var canSeePeople: Bool {
            isParticipant || isCircleMember
        }
    }

    public struct Summary: Sendable, Identifiable, Hashable {
        public let challenge: Challenge
        public let fraction: Double
        public let participantCount: Int
        public let isParticipant: Bool
        public let ownContribution: Double?
        public var id: ChallengeID {
            challenge.id
        }
    }

    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var engine: ChallengeEngine {
        ChallengeEngine(calendar: dependencies.engine.calendar)
    }

    private func circle(_ id: CircleID?) async -> InItCore.Circle? {
        guard let id else { return nil }
        if let manager = dependencies.circleManager, let circle = try? await manager.circle(id: id) {
            return circle
        }
        let known = await ((try? dependencies.circles.circles(containing: dependencies.currentUserID)) ?? [])
            + ((try? dependencies.circles.discoverableCircles()) ?? [])
        return known.first { $0.id == id }
    }

    private func inputs(_ participants: [ChallengeParticipant]) async -> [ChallengeEngine.Input] {
        var result: [ChallengeEngine.Input] = []
        for participant in participants {
            var entries: [ProgressEntry] = []
            for commitment in participant.commitments {
                // If the goal now measures something else, its entries are in a different unit from
                // the commitment that was frozen. They are left out rather than misread.
                guard let goal = try? await dependencies.goals.goal(id: commitment.goalID), goal.ownerID == participant.userID,
                      goal.target.metric == commitment.metric else { continue }
                // Qualifying activity (ADR 0032): a gym goal that counts days brings one entry per day.
                let raw = await ((try? dependencies.goals.entries(for: commitment.goalID)) ?? []).filter(\.isShareable)
                entries += dependencies.engine.commitments.qualifying(raw, for: goal, asOf: dependencies.dateProvider.now())
            }
            result.append(ChallengeEngine.Input(participant: participant, entries: entries))
        }
        return result
    }

    public func progress(for challenge: Challenge) async
        -> (progress: ChallengeProgress, participants: [ChallengeParticipant], circle: InItCore.Circle?) {
        let participants = await dependencies.challenges.participants(of: challenge.id)
        let circle = await circle(challenge.circleID)
        let progress = await engine.progress(
            for: challenge,
            inputs: inputs(participants),
            circle: circle,
            now: dependencies.dateProvider.now()
        )
        return (progress, participants, circle)
    }

    public func summaries(_ challenges: [Challenge]) async -> [Summary] {
        var result: [Summary] = []
        for challenge in challenges {
            let loaded = await progress(for: challenge)
            let own = loaded.progress.standing(of: dependencies.currentUserID)
            result.append(Summary(
                challenge: challenge,
                fraction: loaded.progress.fraction,
                participantCount: loaded.participants.count,
                isParticipant: own != nil,
                ownContribution: own?.contribution
            ))
        }
        return result
    }

    public func detail(_ id: ChallengeID) async throws -> Detail {
        let userID = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let challenge = try await dependencies.challenges.challenge(id: id)
        let loaded = await progress(for: challenge)
        var role: CircleMembershipRole?
        if let circleID = challenge.circleID, let manager = dependencies.circleManager,
           case let .member(found) = await manager.membership(of: userID, in: circleID) {
            role = found
        }
        // Who is taking part is for people inside: someone taking part, or a member of the circle.
        // Anyone else browsing a discoverable challenge gets totals and a count, and no profile is
        // loaded for them at all.
        let isInside = role != nil || loaded.participants.contains { $0.userID == userID }
        let profiles = isInside ? await (try? dependencies.profiles.profiles(for: loaded.participants.map(\.userID))) ?? [] : []
        let goals = await (try? dependencies.goals.goals(ownedBy: userID)) ?? []

        // Keep one board per day so "moved up two places" has something to compare against.
        var changes: [UserID: Int] = [:]
        let scope = LeaderboardScope.challenge(challenge.id)
        if loaded.progress.isRanked {
            let today = dependencies.engine.calendar.startOfDay(for: min(now, challenge.endDate))
            let rows = loaded.progress.standings.compactMap { standing in
                standing.rank.map { LeaderboardSnapshot.Row(userID: standing.userID, rank: $0, score: standing.score) }
            }
            let snapshot = LeaderboardSnapshot(scope: scope, day: today, rows: rows, isFinal: challenge.hasEnded(now))
            let earlier = await dependencies.challenges.snapshots(for: scope).last { $0.day < today }
            changes = snapshot.changes(since: earlier)
            if challenge.hasStarted(now), !rows.isEmpty {
                await dependencies.challenges.save(snapshot)
            }
        }
        return await Detail(
            challenge: challenge,
            circle: loaded.circle,
            participants: loaded.participants,
            progress: loaded.progress,
            profiles: Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            isParticipant: loaded.participants.contains { $0.userID == userID },
            isCircleMember: role != nil,
            canManage: ChallengePolicy.canManage(challenge, actor: userID, role: role),
            rankChanges: changes,
            eligibleGoals: ChallengePolicy.eligibleGoals(goals, for: challenge, circle: loaded.circle),
            history: dependencies.challenges.snapshots(for: scope),
            finalRows: dependencies.challenges.snapshots(for: scope).last(where: \.isFinal)?.rows,
            ownStanding: loaded.progress.standing(of: userID)
        )
    }

    /// Joins with the given goals, frozen as they are right now. Only goals that fit are accepted.
    public func join(_ challenge: Challenge, bringing goals: [Goal]) async throws {
        let circle = await circle(challenge.circleID)
        let eligible = ChallengePolicy.eligibleGoals(
            goals.filter { $0.ownerID == dependencies.currentUserID },
            for: challenge,
            circle: circle
        )
        try await dependencies.challenges.join(
            challenge.id,
            userID: dependencies.currentUserID,
            commitments: eligible.map(ChallengeCommitment.init(goal:)),
            now: dependencies.dateProvider.now()
        )
        await AchievementCenter(dependencies: dependencies).refresh()
    }

    public func leave(_ challenge: Challenge) async {
        await dependencies.challenges.leave(challenge.id, userID: dependencies.currentUserID, now: dependencies.dateProvider.now())
    }

    /// The same facts as `achievementCounts`, one event per challenge, keyed by the challenge so
    /// asking again never counts one twice. Joining is dated by the enrolment; a finish by the end
    /// date (`collective` means the shared target was reached), or the moment a shared target was first seen to be met
    /// (the one fact with no earlier date; the ledger keeps the first event per key). Callers replaying this as
    /// history publish it with `celebrate: false`.
    public func achievementEvents() async -> [AchievementEvent] {
        let userID = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        var events: [AchievementEvent] = []
        for challenge in await dependencies.challenges.challenges(joinedBy: userID) {
            let id = challenge.id.description
            let enrolment = await dependencies.challenges.participants(of: challenge.id).first { $0.userID == userID }
            events.append(.challengeJoined(challengeID: id, at: min(now, enrolment?.joinedAt ?? challenge.startDate)))
            let loaded = await progress(for: challenge)
            let own = loaded.progress.standing(of: userID)?.contribution ?? 0
            if challenge.kind == .collective, own > 0 {
                // The day of a contribution isn't kept; it is dated by the enrolment (a real, old date), never "now".
                events.append(.challengeContributed(challengeID: id, at: min(now, enrolment?.joinedAt ?? challenge.startDate)))
            }
            let targetMet = challenge.kind == .collective && loaded.progress.isComplete
            if own > 0, challenge.hasEnded(now) || targetMet {
                events.append(.challengeCompleted(
                    challengeID: id, collective: targetMet,
                    at: challenge.hasEnded(now) ? min(challenge.endDate, now) : now
                ))
            }
        }
        return events
    }

    /// Counts for achievements: joined, finished, and contributed to a shared total.
    public func achievementCounts() async -> (joined: Int, completed: Int, contributions: Int) {
        let userID = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let joined = await dependencies.challenges.challenges(joinedBy: userID)
        var completed = 0
        var contributions = 0
        for challenge in joined {
            let loaded = await progress(for: challenge)
            let own = loaded.progress.standing(of: userID)?.contribution ?? 0
            if challenge.kind == .collective, own > 0 {
                contributions += 1
            }
            // Finishing means being there with something to show when it ends, or when the shared target is hit.
            if own > 0, challenge.hasEnded(now) || (challenge.kind == .collective && loaded.progress.isComplete) {
                completed += 1
            }
        }
        return (joined.count, completed, contributions)
    }
}
