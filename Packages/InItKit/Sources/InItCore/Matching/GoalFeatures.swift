import Foundation

/// What a commitment measures, in the coarse terms that decide whether two of them can share a target.
public enum MeasureKind: String, Sendable, Codable, Hashable {
    case completion
    case count
    case duration
    case quantity
    case unknown
}

/// The structured meaning of one commitment. This, never the person's own words, is what travels to other
/// people's devices when a goal is discoverable: concepts and rough sizes only.
public struct GoalFeatures: Sendable, Codable, Hashable {
    /// Activity concept ids, strongest first. Empty when nothing in the text was recognised.
    public var concepts: [String]
    public var domain: ActivityDomain
    public var measure: MeasureKind
    /// The target per week in the goal's own unit (minutes, sessions, pages), when the cadence has one.
    public var weeklyAmount: Double?
    /// Times per week the person said they would do it ("three times a week"), when stated.
    public var sessionsPerWeek: Double?
    public var isLimit: Bool
    /// Carries a body, food, sleep or recovery-style meaning: never ranked and never shown with amounts.
    public var isSensitive: Bool

    public init(
        concepts: [String] = [],
        domain: ActivityDomain = .general,
        measure: MeasureKind = .unknown,
        weeklyAmount: Double? = nil,
        sessionsPerWeek: Double? = nil,
        isLimit: Bool = false,
        isSensitive: Bool = false
    ) {
        self.concepts = concepts
        self.domain = domain
        self.measure = measure
        self.weeklyAmount = weeklyAmount
        self.sessionsPerWeek = sessionsPerWeek
        self.isLimit = isLimit
        self.isSensitive = isSensitive
    }

    public var primary: ActivityConcept? {
        concepts.lazy.compactMap { ActivityTaxonomy.byID[$0] }.first
    }

    /// A short, generic name that is safe to show another person ("Running"). Never the person's own title.
    public var label: String {
        if isSensitive {
            return domain.title.capitalized
        }
        return primary?.name ?? domain.title.capitalized
    }
}

public enum GoalFeatureExtractor {
    /// Lower-cases, strips punctuation and reduces plurals, so "Books", "book," and "BOOK" read the same.
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map { word -> String in
                var w = String(word)
                if w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us") {
                    w.removeLast()
                }
                return w
            }
    }

    private struct AliasEntry {
        let tokens: [String]
        let concept: String
    }

    private static let aliasEntries: [AliasEntry] = {
        var seen: [String: String] = [:]
        var result: [AliasEntry] = []
        for concept in ActivityTaxonomy.concepts {
            for alias in concept.aliases {
                let t = tokens(alias)
                guard !t.isEmpty else { continue }
                let key = t.joined(separator: " ")
                if seen[key] == nil {
                    seen[key] = concept.id
                    result.append(AliasEntry(tokens: t, concept: concept.id))
                }
            }
        }
        // Longest phrases first, so "build muscle" wins over "build".
        return result.sorted { $0.tokens.count > $1.tokens.count }
    }()

    /// Alias spellings that map to more than one concept: should always be empty (a test checks it).
    public static var ambiguousAliases: [String] {
        var owner: [String: String] = [:]
        var bad: [String] = []
        for concept in ActivityTaxonomy.concepts {
            for alias in concept.aliases {
                let key = tokens(alias).joined(separator: " ")
                if let existing = owner[key], existing != concept.id {
                    bad.append(key)
                }
                owner[key] = concept.id
            }
        }
        return bad
    }

    /// Concept ids named by the text, in the order they appear, each at most once.
    public static func concepts(in text: String) -> [String] {
        let words = tokens(text)
        var used = [Bool](repeating: false, count: words.count)
        var found: [(Int, String)] = []
        for entry in aliasEntries {
            let n = entry.tokens.count
            guard n <= words.count else { continue }
            var i = 0
            while i + n <= words.count {
                if !used[i ..< i + n].contains(true), Array(words[i ..< i + n]) == entry.tokens {
                    for j in i ..< i + n {
                        used[j] = true
                    }
                    found.append((i, entry.concept))
                }
                i += 1
            }
        }
        var ordered: [String] = []
        for (_, id) in found.sorted(by: { $0.0 < $1.0 }) where !ordered.contains(id) {
            ordered.append(id)
        }
        return ordered
    }

    /// "three times a week", "3x weekly", "twice a week", "every day".
    public static func sessionsPerWeek(in text: String) -> Double? {
        let words = tokens(text)
        let numberWords: [String: Double] = [
            "one": 1, "once": 1, "two": 2, "twice": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        ]
        func number(_ word: String) -> Double? {
            if let n = numberWords[word] {
                return n
            }
            if word.hasSuffix("x"), let n = Double(word.dropLast()) {
                return n
            }
            return Double(word)
        }
        for (i, word) in words.enumerated() {
            guard let n = number(word), n >= 1, n <= 14 else { continue }
            let next = Array(words.dropFirst(i + 1).prefix(3))
            if next.contains(where: { $0 == "time" || $0 == "x" }) || word.hasSuffix("x") || word == "once" || word == "twice" {
                if next.contains("week") || next.contains("weekly") {
                    return n
                }
                if next.contains("day") || next.contains("daily") {
                    return n * 7
                }
            }
        }
        if words.contains("daily") || (words.contains("every") && words.contains("day")) || words.contains("everyday") {
            return 7
        }
        return nil
    }

    public static func features(for goal: Goal) -> GoalFeatures {
        let text = [goal.title, goal.detail ?? ""].joined(separator: " ")
        var found = concepts(in: text)
        let tags = SensitiveMetricTag.detect(in: "\(text) \(goal.target.metric.unitLabel)")
        let sensitive = goal.category.isSensitiveByDefault || !tags.isEmpty || goal.healthKind != nil && goal.category == .wellness
        let measure: MeasureKind = switch goal.target.metric {
        case .completion: .completion
        case .count: .count
        case .duration: .duration
        case .quantity: .quantity
        }
        let weekly: Double? = switch goal.target.cadence {
        case .daily: goal.target.value * 7
        case .weekly: goal.target.value
        case .monthly: goal.target.value / 4.345
        case .total: nil
        }
        // Text that names nothing falls back to what the person chose as the category.
        if found.isEmpty, let fallback = fallbackConcept(for: goal.category) {
            found = [fallback]
        }
        let domain = ActivityTaxonomy.byID[found.first ?? ""]?.domain ?? domain(for: goal.category)
        var sessions = sessionsPerWeek(in: text)
        if sessions == nil, measure == .completion || measure == .count {
            if case .weekly = goal.target.cadence {
                sessions = goal.target.value
            }
            if case .daily = goal.target.cadence {
                sessions = 7
            }
        }
        return GoalFeatures(
            concepts: found,
            domain: domain,
            measure: measure,
            weeklyAmount: sensitive ? nil : weekly,
            sessionsPerWeek: sensitive ? nil : sessions,
            isLimit: goal.target.isLimit,
            isSensitive: sensitive
        )
    }

    static func domain(for category: GoalCategory) -> ActivityDomain {
        switch category {
        case .fitness, .sports: .fitness
        case .education: .study
        case .programming, .technology: .programming
        case .reading: .reading
        case .creative: .art
        case .music: .music
        case .career: .career
        case .finance: .finance
        case .wellness: .mindfulness
        default: .general
        }
    }

    static func fallbackConcept(for category: GoalCategory) -> String? {
        switch category {
        case .education: "studying"
        case .programming: "coding"
        case .reading: "reading"
        case .music: "instrument"
        default: nil
        }
    }
}
