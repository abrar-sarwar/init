import Foundation
import InItCore

/// Everything the app does with goal matching: publishing what a person chose to make discoverable, finding people with
/// related commitments, remembering what they dismissed, and turning a match into a shared commitment.
///
/// Matching reads other people's goals only through `GoalDiscoveryRepository`, which carries derived meaning ("running, about
/// three a week") and never titles, descriptions or progress, and which the server limits to friends and circle-mates. A
/// person's own commitment stays the source of truth: a shared commitment points at the people, not at a copy of the goal.
public struct GoalMatchingService: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var me: UserID {
        dependencies.currentUserID
    }

    private var now: Date {
        dependencies.dateProvider.now()
    }

    // MARK: Publishing

    /// Keeps what's discoverable in step with the goal: published when the person consented, withdrawn otherwise (consent
    /// taken back, goal archived or turned into a limit). Safe to call after every save.
    public func sync(_ goal: Goal) async {
        guard goal.ownerID == me else { return }
        if let signal = DiscoverabilityPolicy.signal(for: goal, now: now) {
            try? await dependencies.goalDiscovery.publish(signal)
        } else {
            try? await dependencies.goalDiscovery.withdraw(goalID: goal.id, owner: me)
        }
    }

    /// Everything of the person's own, re-published after sign-in or when consent changes in bulk.
    public func syncAll() async {
        for goal in await (try? dependencies.goals.goals(ownedBy: me)) ?? [] {
            await sync(goal)
        }
    }

    // MARK: Matching

    private func context(for goal: Goal, signals: [DiscoveredSignal]) async -> GoalMatchRanker.Context {
        let blocked = await dependencies.blocks.hidden(from: me)
        var dismissed: Set<String> = []
        var engagement: [UserID: Int] = [:]
        for item in signals {
            let key = "match|\(goal.id.rawValue.uuidString)|\(item.signal.goalID.rawValue.uuidString)"
            if await dependencies.matchDismissals.isDismissed(key: key, now: now) {
                dismissed.insert(key)
            }
            if engagement[item.signal.ownerID] == nil {
                engagement[item.signal.ownerID] = await dependencies.matchDismissals.engagementCount(with: item.signal.ownerID)
            }
        }
        return GoalMatchRanker.Context(now: now, blocked: blocked, engagement: engagement, dismissedKeys: dismissed)
    }

    /// People whose commitments are compatible with this one, best first. Empty if the person hasn't made this goal
    /// discoverable themselves: matching goes both ways or not at all.
    public func matches(for goal: Goal) async -> [GoalMatch] {
        guard goal.ownerID == me, goal.matchingConsent == .allowed else { return [] }
        let signals = await (try? dependencies.goalDiscovery.signals(visibleTo: me)) ?? []
        let ctx = await context(for: goal, signals: signals)
        return GoalMatchRanker.matches(for: goal, among: signals, context: ctx)
    }

    /// The single best match across the person's goals worth showing on Today: strong, from someone close, and not dismissed.
    /// Today never shows more than this one.
    public func todaysSuggestion() async -> (goal: Goal, matches: [GoalMatch])? {
        let goals = await ((try? dependencies.goals.goals(ownedBy: me)) ?? []).filter { !$0.isArchived && $0.matchingConsent == .allowed }
        var best: (Goal, [GoalMatch], Double)?
        for goal in goals {
            let found = await matches(for: goal)
            guard GoalMatchRanker.isWorthSurfacing(found), let top = found.first else { continue }
            if best == nil || top.rank > best!.2 {
                best = (goal, found, top.rank)
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    public func dismiss(_ match: GoalMatch, for goal: Goal) async {
        let until = Calendar.current.date(byAdding: .day, value: GoalMatchRanker.dismissalDays, to: now) ?? now
        let signals = await (try? dependencies.goalDiscovery.signals(visibleTo: me)) ?? []
        for item in signals where item.signal.id == match.signalID {
            await dependencies.matchDismissals.dismiss(key: match.dismissalKey(for: goal.id, signal: item.signal), until: until)
        }
    }

    /// Opening a match or inviting someone lifts that person in future rankings.
    public func recordEngagement(with users: [UserID]) async {
        for user in users {
            await dependencies.matchDismissals.recordEngagement(with: user, now: now)
        }
    }

    // MARK: Circles

    /// "Things we have in common" for one circle the person belongs to.
    public func commonGround(in circle: Circle) async -> [CircleCommonGround] {
        let signals = await (try? dependencies.goalDiscovery.signals(visibleTo: me)) ?? []
        let blocked = await dependencies.blocks.hidden(from: me)
        let mine = await ((try? dependencies.goals.goals(ownedBy: me)) ?? []).compactMap { DiscoverabilityPolicy.signal(for: $0, now: now) }
        return CircleCommonGround.summarize(signals: signals, in: circle.id, viewer: me, viewerSignals: mine, blocked: blocked)
    }

    /// People in the circle in one area who made their goals discoverable, with what they're doing in generic words.
    public func participants(in ground: CircleCommonGround, circle: Circle) async -> [(profile: UserProfile, label: String)] {
        let signals = await (try? dependencies.goalDiscovery.signals(visibleTo: me)) ?? []
        let ids = ground.people.filter { $0 != me }
        let profiles = await (try? dependencies.profiles.profiles(for: ids)) ?? []
        let byID = Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { id in
            guard let profile = byID[id],
                  let signal = signals
                      .first(where: {
                          $0.signal.ownerID == id && $0.sharedCircles.contains(circle.id) && $0.signal.features.domain == ground.domain
                      })
            else { return nil }
            return (profile, signal.signal.features.label)
        }
    }

    // MARK: Shared commitments

    public struct Draft: Sendable, Hashable {
        public var title: String
        public var mode: CommitmentMode
        public var days: Int
        public var invitees: [UserID]
        public var circleID: CircleID?
        public var dailyTarget: Double
        public var unitLabel: String
        public var category: GoalCategory
        /// Only for "together": one shared total.
        public var sharedTarget: Double

        public static let durations = [7, 14, 30, 60]
    }

    /// A starting point built from the person's own goal and the people they chose. All of it can be changed.
    public func draft(for goal: Goal, inviting matches: [GoalMatch]) -> Draft {
        let features = GoalFeatureExtractor.features(for: goal)
        let label = features.primary?.name ?? goal.category.displayName
        let daily: Double = switch goal.target.cadence {
        case .daily: goal.target.value
        case .weekly: max(1, (goal.target.value / 7).rounded(.up))
        case .monthly, .total: 1
        }
        let unit = goal.target.metric.unitLabel
        let body = features.isSensitive
        let days = 30
        return Draft(
            title: String("\(label) together".prefix(60)), mode: body ? .sideBySide : .sideBySide, days: days,
            invitees: matches.map(\.userID), circleID: nil, dailyTarget: daily, unitLabel: unit, category: goal.category,
            sharedTarget: daily * Double(days) * Double(matches.count + 1)
        )
    }

    public enum DraftError: Error, LocalizedError, Sendable {
        case nobodyToInvite
        public var errorDescription: String? {
            "Pick at least one friend to invite."
        }
    }

    /// Creates the commitment with the person in it, invites the chosen people, and records that they were chosen. The
    /// commitment counts what each member's own goals record, so nothing is entered twice and the same Health activity can't
    /// be counted twice.
    public func create(_ draft: Draft, from goal: Goal) async throws -> GroupCommitment {
        guard !draft.invitees.isEmpty else { throw DraftError.nobodyToInvite }
        let timeZone = TimeZone.current.identifier
        let start = MemberCalendar.localDay(of: now, timeZoneID: timeZone)
        let end = LocalDay(ordinal: start.ordinal + max(1, draft.days) - 1)
        var metric = CommitmentMetric(category: draft.category, unitLabel: draft.unitLabel)
        metric.tags.formUnion(SensitiveMetricTag.detect(in: "\(draft.title) \(draft.unitLabel)"))
        let commitment = try GroupCommitment(
            circleID: draft.circleID, creatorID: me, title: draft.title, mode: draft.mode, metric: metric,
            sharedTarget: draft.mode == .together ? draft.sharedTarget : 0, dailyTarget: draft.dailyTarget,
            startDay: start, endDay: end, createdAt: now
        )
        try await dependencies.groupCommitments.create(commitment, settings: ParticipationSettings(timeZoneID: timeZone), viewer: me)
        _ = try await dependencies.groupCommitments.invite(draft.invitees, to: commitment.id, viewer: me)
        await recordEngagement(with: draft.invitees)
        return commitment
    }
}
