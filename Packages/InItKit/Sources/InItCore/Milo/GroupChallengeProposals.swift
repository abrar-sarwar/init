import Foundation

/// A challenge Milo suggests for a group. It is only ever a draft: the person reviews it in the
/// challenge editor and confirms before anything is created or anyone is invited. Milo never
/// creates a challenge, sends an invitation or touches anyone's goals.
public struct GroupChallengeProposal: Identifiable, Sendable, Hashable, Codable {
    public let id: String
    public var title: String
    /// Why it fits, in a sentence.
    public var reason: String
    public var days: Int
    public var kind: ChallengeKind
    public var measure: ChallengeMeasure
    /// Collective: the shared total. In the measure's base unit (seconds for time).
    public var target: Double
    public var category: GoalCategory
    /// What each person commits to, in words.
    public var commitment: String
    /// How many people it suits.
    public var suggestedPeople: ClosedRange<Int>
    public var milestones: [String]

    public init(
        id: String,
        title: String,
        reason: String,
        days: Int,
        kind: ChallengeKind,
        measure: ChallengeMeasure,
        target: Double,
        category: GoalCategory,
        commitment: String,
        suggestedPeople: ClosedRange<Int>,
        milestones: [String]
    ) {
        self.id = id
        self.title = title
        self.reason = reason
        self.days = days
        self.kind = kind
        self.measure = measure
        self.target = target
        self.category = category
        self.commitment = commitment
        self.suggestedPeople = suggestedPeople
        self.milestones = milestones
    }

    /// The draft the editor opens with. Starts at the next midnight in the person's calendar.
    public func draft(creator: UserID, now: Date, calendar: Calendar) -> Challenge {
        let start = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let end = calendar.date(byAdding: .day, value: days, to: start) ?? start.addingTimeInterval(Double(days) * 86_400)
        return Challenge(
            circleID: nil, creatorID: creator, title: title, detail: "\(reason) \(commitment)", startDate: start, endDate: end,
            kind: kind, measure: measure, target: target, categories: [category]
        )
    }
}

/// Group challenge ideas from plain rules: the words of the request, the person's own interests,
/// and how many friends they have. Nothing about anyone else is read: not their goals, health,
/// meals or conversations. Used when no cloud model is available, and as the safe fallback.
public enum GroupChallengeIdeas {
    /// Whether a message is asking for a challenge for a group.
    public static func isRequest(_ text: String) -> Bool {
        let lowered = text.lowercased()
        let wantsChallenge = ["challenge", "together", "with my friends", "with friends", "our circle", "as a group", "productive"]
            .contains { lowered.contains($0) }
        let isGroup = ["friends", "circle", "us ", "we ", "our ", "group", "together", "me and"].contains { lowered.contains($0) }
        return wantsChallenge && isGroup || lowered.contains("group challenge") || lowered.contains("challenge for")
    }

    /// Ideas for a request, best first. Different every time `skip` grows, for "suggest another".
    public static func proposals(for text: String, interests: [GoalCategory], friendCount: Int) -> [GroupChallengeProposal] {
        let lowered = text.lowercased()
        let days = requestedDays(lowered)
        let people = max(2, min(8, friendCount + 1))
        var ideas = catalog(days: days, people: people)
        // What the request names comes first, then the person's own interests, then the rest.
        let named = ideas.filter { idea in keywords[idea.category, default: []].contains { lowered.contains($0) } }
        let liked = ideas.filter { interests.contains($0.category) && !named.contains($0) }
        let rest = ideas.filter { !named.contains($0) && !liked.contains($0) }
        ideas = named + liked + rest
        // Sensitive areas are never offered as a group challenge.
        return ideas.filter { !$0.category.isSensitiveByDefault }
    }

    static func requestedDays(_ text: String) -> Int {
        if text.contains("weekend") {
            return 2
        }
        if text.contains("finals") || text.contains("exam") {
            return 14
        }
        let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
        if let days = numbers.first(where: { (2 ... 90).contains($0) }), text.contains("day") {
            return days
        }
        if text.contains("month") {
            return 30
        }
        if text.contains("two week") || text.contains("2 week") {
            return 14
        }
        return 14
    }

    static let keywords: [GoalCategory: [String]] = [
        .education: ["study", "finals", "exam", "learn", "class", "course"],
        .programming: ["code", "coding", "program", "build", "ship", "app"],
        .reading: ["read", "book"],
        .fitness: ["walk", "run", "move", "workout", "gym", "active"],
        .creative: ["draw", "write", "create", "art", "music"],
        .hobby: ["new", "hobby", "cook", "something"],
    ]

    static func catalog(days: Int, people: Int) -> [GroupChallengeProposal] {
        let span = days == 2 ? "this weekend" : "\(days) days"
        let hours = max(1, days) * people
        return [
            GroupChallengeProposal(
                id: "study-\(days)", title: days == 14 ? "Two-week study sprint" : "Study sprint",
                reason: "Everyone studies their own subject, and the hours add up together.",
                days: days, kind: .collective, measure: .duration, target: Double(hours) * 3600, category: .education,
                commitment: "About an hour of focused study a day each, in Lock In sessions if you like.", suggestedPeople: 2 ... 8,
                milestones: ["First shared focus session", "Halfway to the group's hours", "Every hour together"]
            ),
            GroupChallengeProposal(
                id: "code-\(days)", title: "\(days)-day coding challenge",
                reason: "Different projects, the same rhythm: a little code every day.",
                days: days, kind: .parallel, measure: .commitment, target: 0, category: .programming,
                commitment: "30 minutes of coding a day each, on whatever you're building.", suggestedPeople: 2 ... 6,
                milestones: ["First week kept", "Ship something small", "Show each other what you built"]
            ),
            GroupChallengeProposal(
                id: "read-\(days)", title: "Read together", reason: "Each person reads their own book; the pages add up as a group.",
                days: days, kind: .collective, measure: .count(unitLabel: "pages"), target: Double(days * people * 15), category: .reading,
                commitment: "About 15 pages a day each.", suggestedPeople: 2 ... 8,
                milestones: ["A quarter of the pages", "Halfway", "Every page read"]
            ),
            GroupChallengeProposal(
                id: "move-\(days)", title: "Move every day",
                reason: "A short walk or workout each, counted as sessions rather than distance, so every pace counts.",
                days: days, kind: .collective, measure: .sessions(unitLabel: "sessions"), target: Double(days * people), category: .fitness,
                commitment: "One session of movement a day, any kind.", suggestedPeople: 2 ... 8,
                milestones: ["Everyone moved once", "Halfway", "The group's goal"]
            ),
            GroupChallengeProposal(
                id: "learn-\(days)", title: "Learn something new together", reason: "Pick one new skill each and practise it \(span).",
                days: days, kind: .parallel, measure: .commitment, target: 0, category: .hobby,
                commitment: "20 minutes of practice a day on your new thing.", suggestedPeople: 2 ... 6,
                milestones: ["First practice", "Teach each other one thing", "Show what you learned"]
            ),
            GroupChallengeProposal(
                id: "create-\(days)", title: "Make something every day", reason: "Small daily pieces, shared with each other at the end.",
                days: days, kind: .parallel, measure: .commitment, target: 0, category: .creative,
                commitment: "One small piece a day: a sketch, a paragraph, a melody.", suggestedPeople: 2 ... 6,
                milestones: ["Seven pieces", "Share your favourite", "A full run"]
            ),
        ]
    }
}
