import Foundation

/// Turns an AI goal draft into a `GoalProposal` the existing goal system understands, or refuses it.
///
/// The model chooses words and numbers; this decides whether they are allowed. Categories, metrics
/// and cadences must be ones the domain has; targets must be positive and below fixed ceilings
/// (the same ones the gateway applies); tracking options come only from `TrackingRegistry`, so a
/// draft can never claim an integration that doesn't exist. Specialised health setups are never
/// produced here. The proposal still has to be confirmed (or edited) by the person, and is then
/// saved through the ordinary goal path.
public enum AIGoalDraftValidator {
    public enum Rejection: Error, Sendable, Equatable {
        case emptyTitle
        case unknownMetric
        case unknownCadence
        case nonPositiveTarget
        case tooDemanding
        case unsafeContent
    }

    /// Per-period ceilings in user units (minutes for duration). Mirrors `GOAL_CEILINGS` in validate.ts.
    public static func ceiling(metric: String, cadence: String) -> Double? {
        let table: [String: [String: Double]] = [
            "count": ["daily": 20, "weekly": 14, "monthly": 60],
            "duration": ["daily": 180, "weekly": 900, "monthly": 3000],
            "quantity": ["daily": 100_000, "weekly": 300_000, "monthly": 1_000_000],
            "completion": ["daily": 1, "weekly": 1, "monthly": 1],
        ]
        return table[metric]?[cadence]
    }

    private static let unsafe = #"\b(fast(ing)?|starv|purg|no food|cold turkey|detox|\d{3} ?cal(orie)?s?)\b"#

    public static func proposal(from draft: AIGoalDraft) -> Result<GoalProposal, Rejection> {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return .failure(.emptyTitle) }
        let text = "\(title) \(draft.description ?? "") \(draft.explanation)"
        guard text.range(of: unsafe, options: [.regularExpression, .caseInsensitive]) == nil else { return .failure(.unsafeContent) }

        let cadence: GoalCadence
        switch draft.cadence {
        case "daily": cadence = .daily
        case "weekly": cadence = .weekly
        case "monthly": cadence = .monthly
        default: return .failure(.unknownCadence)
        }
        guard let ceiling = ceiling(metric: draft.metric, cadence: draft.cadence) else { return .failure(.unknownMetric) }
        guard draft.target.isFinite, draft.target > 0 else { return .failure(.nonPositiveTarget) }
        guard draft.metric == "completion" || draft.target <= ceiling else { return .failure(.tooDemanding) }

        let unit = String(draft.unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().prefix(20))
        let target: GoalTarget
        switch draft.metric {
        case "completion":
            target = .completion(cadence: cadence)
        case "duration":
            target = GoalTarget(metric: .duration, value: (draft.target * 60).rounded(), cadence: cadence)
        case "count":
            target = GoalTarget(
                metric: .count(unitLabel: unit.isEmpty ? "times" : unit),
                value: max(1, draft.target.rounded()),
                cadence: cadence
            )
        case "quantity":
            target = GoalTarget(metric: .quantity(unitLabel: unit.isEmpty ? "units" : unit), value: draft.target, cadence: cadence)
        default:
            return .failure(.unknownMetric)
        }
        let category = AIWireNames.category(draft.category) ?? .other
        let sources = TrackingRegistry.suitableSources(metric: target.metric, category: category, hint: title)
        var notes: [String] = []
        let names = sources.compactMap { TrackingSource.source($0)?.title }
        if names.isEmpty {
            notes.append("You check this in yourself.")
        } else {
            notes.append("Check in yourself, or connect: \(names.prefix(3).joined(separator: ", ")).")
        }
        if let description = draft.description?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
            notes.insert(String(description.prefix(200)), at: 0)
        }
        let milestone = draft.milestone?.trimmingCharacters(in: .whitespacesAndNewlines)
        return .success(GoalProposal(
            title: String(title.prefix(60)),
            category: category,
            target: target,
            rationale: String(draft.explanation.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240)),
            milestones: milestone.map { $0.isEmpty ? [] : [String($0.prefix(90))] } ?? [],
            healthKind: nil,
            notes: notes
        ))
    }
}
