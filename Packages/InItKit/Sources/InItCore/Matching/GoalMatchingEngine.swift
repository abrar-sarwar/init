import Foundation

/// How two commitments relate. Only `identical` and `compatible` ever become a suggestion.
public enum GoalRelation: String, Sendable, Codable, Hashable, Comparable {
    case none
    /// Same area of life only (running and lifting are both fitness).
    case related
    /// The same activity with different targets, or the same family of activity.
    case compatible
    /// The same activity measured the same way at a similar size.
    case identical

    private var rank: Int {
        switch self {
        case .none: 0
        case .related: 1
        case .compatible: 2
        case .identical: 3
        }
    }

    public static func < (lhs: GoalRelation, rhs: GoalRelation) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// An optional model that judges how alike two phrases are, 0 to 1. The engine runs without one. A bundled
/// embedding model can be added later by conforming to this: nothing in the engine changes.
public protocol SemanticSimilarityProviding: Sendable {
    func similarity(between a: String, and b: String) -> Double?
}

public struct GoalMatchEvidence: Sendable, Hashable {
    public let relation: GoalRelation
    /// 0 to 1.
    public let score: Double
    public let reasons: [String]
    /// Their target is within a factor of 1.25 of yours (both known).
    public let similarSize: Bool
}

public enum GoalMatchingEngine {
    /// Below this a match is never offered as a suggestion.
    public static let suggestionThreshold = 0.6
    /// Below this a match is not even counted as common ground.
    public static let commonGroundThreshold = 0.35

    /// How alike two commitments are. Symmetric. Limits and sensitive commitments are only ever matched to the same
    /// kind of thing, and never score as identical, so a suggestion can't push anyone's personal target.
    public static func compare(
        _ a: GoalFeatures,
        _ b: GoalFeatures,
        semantic: (any SemanticSimilarityProviding)? = nil
    ) -> GoalMatchEvidence {
        if a.isLimit != b.isLimit {
            return GoalMatchEvidence(relation: .none, score: 0, reasons: [], similarSize: false)
        }
        guard let ca = a.primary, let cb = b.primary else {
            return GoalMatchEvidence(relation: .none, score: 0, reasons: [], similarSize: false)
        }
        var relation: GoalRelation = .none
        var score = 0.0
        var reasons: [String] = []
        let similar = similarSize(a, b)
        if ca.id == cb.id {
            // "Identical" needs both sizes known and close. Unknown or different sizes are only compatible, so nobody is
            // told their target matches when it might not.
            if similar {
                relation = .identical
                score = 0.92
                reasons.append("Both \(ca.name.lowercased())")
            } else {
                relation = .compatible
                score = 0.78
                reasons.append("Both \(ca.name.lowercased()), at different sizes")
            }
        } else if ca.family == cb.family, ca.isFamilyLevel != cb.isFamilyLevel {
            relation = .compatible
            score = 0.72
            reasons.append("\(ca.name) and \(cb.name) go together")
        } else if ca.family == cb.family {
            relation = .compatible
            score = 0.64
            reasons.append("Same kind of goal: \(ca.name.lowercased()) and \(cb.name.lowercased())")
        } else if ca.domain == cb.domain {
            relation = .related
            score = 0.42
            reasons.append("Both about \(ca.domain.title)")
        }
        if relation != .none {
            // Measuring the same way and on the same rhythm makes a shared commitment easier, never harder.
            if a.measure == b.measure, a.measure != .unknown {
                score += 0.04
            }
            if let x = a.sessionsPerWeek, let y = b.sessionsPerWeek, abs(x - y) <= 1 {
                score += 0.03
            }
            if relation == .identical {
                score = min(score, 1)
            } else {
                score = min(score, 0.89)
            }
        }
        if let semantic, relation < .compatible, let value = semantic.similarity(between: ca.name, and: cb.name), value >= 0.85 {
            let blended = 0.6 * value
            if blended > score {
                relation = .compatible
                score = blended
                reasons.append("Similar goals")
            }
        }
        if a.isSensitive || b.isSensitive, relation == .identical {
            // Sensitive commitments are never declared the same: only that they are in the same space.
            relation = .compatible
            score = min(score, 0.8)
        }
        return GoalMatchEvidence(relation: relation, score: score, reasons: reasons, similarSize: similar)
    }

    static func similarSize(_ a: GoalFeatures, _ b: GoalFeatures) -> Bool {
        guard a.measure == b.measure, let x = a.weeklyAmount, let y = b.weeklyAmount, x > 0, y > 0 else { return false }
        let ratio = max(x, y) / min(x, y)
        return ratio <= 1.25
    }
}
