import Foundation

public struct GoalMatch: Identifiable, Sendable, Hashable {
    public let signalID: DiscoverableSignalID
    public let userID: UserID
    public let relation: GoalRelation
    public let score: Double
    /// Relevance blended with how close the person is, how recent the signal is and past engagement. For ordering only.
    public let rank: Double
    /// Generic name of what they are doing ("Running"), never their own words.
    public let label: String
    public let reasons: [String]
    public let proximity: DiscoveredSignal.Proximity
    public let sharedCircles: [CircleID]
    public let features: GoalFeatures

    public var id: DiscoverableSignalID {
        signalID
    }

    /// Stable key for dismissing this suggestion: your goal and their goal.
    public func dismissalKey(for goal: GoalID, signal: DiscoverableGoalSignal) -> String {
        "match|\(goal.rawValue.uuidString)|\(signal.goalID.rawValue.uuidString)"
    }
}

public enum GoalMatchRanker {
    public struct Context: Sendable {
        public var now: Date
        public var blocked: Set<UserID>
        public var engagement: [UserID: Int]
        public var dismissedKeys: Set<String>
        public var semantic: (any SemanticSimilarityProviding)?

        public init(
            now: Date,
            blocked: Set<UserID> = [],
            engagement: [UserID: Int] = [:],
            dismissedKeys: Set<String> = [],
            semantic: (any SemanticSimilarityProviding)? = nil
        ) {
            self.now = now
            self.blocked = blocked
            self.engagement = engagement
            self.dismissedKeys = dismissedKeys
            self.semantic = semantic
        }
    }

    /// How long a dismissed match stays hidden.
    public static let dismissalDays = 30

    /// Matches for one of the viewer's goals, best first. Drops blocked people, the viewer, dismissed pairs and anything
    /// below `minimum`. People appear at most once, with their best match.
    public static func matches(
        for goal: Goal,
        among signals: [DiscoveredSignal],
        context: Context,
        minimum: Double = GoalMatchingEngine.suggestionThreshold
    ) -> [GoalMatch] {
        let mine = GoalFeatureExtractor.features(for: goal)
        guard !mine.isLimit, mine.primary != nil else { return [] }
        var best: [UserID: GoalMatch] = [:]
        for item in signals {
            let signal = item.signal
            guard signal.ownerID != goal.ownerID, !context.blocked.contains(signal.ownerID) else { continue }
            let key = "match|\(goal.id.rawValue.uuidString)|\(signal.goalID.rawValue.uuidString)"
            guard !context.dismissedKeys.contains(key) else { continue }
            let evidence = GoalMatchingEngine.compare(mine, signal.features, semantic: context.semantic)
            guard evidence.score >= minimum, evidence.relation >= .compatible else { continue }
            let match = GoalMatch(
                signalID: signal.id,
                userID: signal.ownerID,
                relation: evidence.relation,
                score: evidence.score,
                rank: rank(score: evidence.score, item: item, context: context),
                label: signal.features.label,
                reasons: evidence.reasons,
                proximity: item.proximity,
                sharedCircles: item.sharedCircles,
                features: signal.features
            )
            if let existing = best[signal.ownerID], existing.rank >= match.rank {
                continue
            }
            best[signal.ownerID] = match
        }
        return best.values.sorted { ($0.rank, $1.userID.rawValue.uuidString) > ($1.rank, $0.userID.rawValue.uuidString) }
    }

    static func rank(score: Double, item: DiscoveredSignal, context: Context) -> Double {
        let proximity: Double = switch item.proximity {
        case .friend: 1
        case let .circleMate(shared): min(0.5 + Double(shared) * 0.15, 0.85)
        }
        let ageDays = max(0, context.now.timeIntervalSince(item.signal.publishedAt) / 86_400)
        let freshness = max(0, 1 - ageDays / 60)
        let engaged = min(Double(context.engagement[item.signal.ownerID] ?? 0), 5) / 5
        return score * 0.6 + proximity * 0.2 + freshness * 0.1 + engaged * 0.1
    }

    /// Whether this goal is worth interrupting for: a clearly relevant match from someone close. Today shows at most one.
    public static func isWorthSurfacing(_ matches: [GoalMatch]) -> Bool {
        matches.contains { $0.relation >= .compatible && $0.score >= 0.7 }
    }
}

/// What a circle has in common, by area of life. Counts people who have chosen to be discoverable, and only shows an
/// area when at least two of them are in it, so nobody is singled out by a count of one.
public struct CircleCommonGround: Sendable, Hashable, Identifiable {
    public let domain: ActivityDomain
    public let people: [UserID]
    public let families: [ActivityFamily]
    public var id: ActivityDomain {
        domain
    }

    public var count: Int {
        people.count
    }

    public static func summarize(
        signals: [DiscoveredSignal],
        in circle: CircleID,
        viewer: UserID,
        viewerSignals: [DiscoverableGoalSignal] = [],
        blocked: Set<UserID> = []
    ) -> [CircleCommonGround] {
        var byDomain: [ActivityDomain: Set<UserID>] = [:]
        var families: [ActivityDomain: Set<ActivityFamily>] = [:]
        func add(_ signal: DiscoverableGoalSignal) {
            guard !signal.features.isSensitive else { return }
            let domain = signal.features.domain
            byDomain[domain, default: []].insert(signal.ownerID)
            if let family = signal.features.primary?.family {
                families[domain, default: []].insert(family)
            }
        }
        for item in signals where item.sharedCircles.contains(circle) && !blocked.contains(item.signal.ownerID) {
            add(item.signal)
        }
        viewerSignals.forEach(add)
        _ = viewer
        return byDomain
            .filter { $0.value.count >= 2 }
            .map { CircleCommonGround(
                domain: $0.key,
                people: $0.value.sorted { $0.rawValue.uuidString < $1.rawValue.uuidString },
                families: (families[$0.key] ?? []).sorted { $0.rawValue < $1.rawValue }
            ) }
            .sorted { ($0.count, $1.domain.rawValue) > ($1.count, $0.domain.rawValue) }
    }
}
