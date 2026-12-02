import Foundation

/// A nudge to focus with friends, built from commitments people chose to make discoverable. Never from anyone's words.
public struct FocusSuggestion: Identifiable, Sendable, Hashable {
    public let id: String
    public let headline: String
    public let detail: String
    public let actionTitle: String
    public let plan: FocusPlan
    public let roomTitle: String

    public init(id: String, headline: String, detail: String, actionTitle: String, plan: FocusPlan, roomTitle: String) {
        self.id = id
        self.headline = headline
        self.detail = detail
        self.actionTitle = actionTitle
        self.plan = plan
        self.roomTitle = roomTitle
    }
}

public enum FocusSuggestionBuilder {
    /// Areas where sitting down together to focus makes sense.
    static let focusDomains: Set<ActivityDomain> = [.study, .programming, .reading, .writing, .music, .art, .career]

    /// At most one suggestion: the area where the person has a commitment and the most friends do too. Needs at least one
    /// other person, so a suggestion never describes a single individual's goal.
    public static func suggestion(goals: [Goal], matches: [GoalMatch], now _: Date = Date()) -> FocusSuggestion? {
        let myDomains = Set(goals.filter { !$0.isArchived && $0.matchingConsent != .declined }
            .map { GoalFeatureExtractor.features(for: $0).domain })
        var byDomain: [ActivityDomain: Set<UserID>] = [:]
        for match in matches where match.relation >= .compatible && !match.features.isSensitive {
            let domain = match.features.domain
            guard focusDomains.contains(domain), myDomains.contains(domain) else { continue }
            byDomain[domain, default: []].insert(match.userID)
        }
        guard let best = byDomain.max(by: { ($0.value.count, $1.key.rawValue) < ($1.value.count, $0.key.rawValue) }),
              !best.value.isEmpty else { return nil }
        let count = best.value.count
        let area = best.key.title
        let who = count == 1 ? "A friend is" : "\(spelled(count)) friends are"
        return FocusSuggestion(
            id: "focus-suggest|\(best.key.rawValue)",
            headline: "\(who) working on \(area) too.",
            detail: "Start a 50-minute \(area) session together?",
            actionTitle: "Set up a room",
            plan: .shared(minutes: 50),
            roomTitle: "\(area.capitalized) session"
        )
    }

    static func spelled(_ n: Int) -> String {
        ["Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"][min(max(n, 0), 9)] + (n > 9 ? "+" : "")
    }
}
