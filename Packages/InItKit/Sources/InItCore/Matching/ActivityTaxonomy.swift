import Foundation

/// The broad area a commitment belongs to. Two commitments in one domain are at most loosely related.
public enum ActivityDomain: String, Sendable, Codable, CaseIterable, Hashable {
    case fitness
    case study
    case programming
    case reading
    case writing
    case music
    case art
    case career
    case mindfulness
    case finance
    case general

    public var title: String {
        switch self {
        case .fitness: "fitness"
        case .study: "studying"
        case .programming: "programming"
        case .reading: "reading"
        case .writing: "writing"
        case .music: "music"
        case .art: "art"
        case .career: "career"
        case .mindfulness: "mindfulness"
        case .finance: "money"
        case .general: "habits"
        }
    }
}

/// A narrower group inside a domain, such as cardio or strength. Siblings in one family are compatible.
public enum ActivityFamily: String, Sendable, Codable, CaseIterable, Hashable {
    case cardio
    case strength
    case mobility
    case sports
    case coursework
    case languages
    case coding
    case books
    case writing
    case instruments
    case drawing
    case jobSearch
    case meditation
    case saving
    case general
}

/// One kind of activity. `isFamilyLevel` concepts ("cardio") stand for the whole family.
public struct ActivityConcept: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let domain: ActivityDomain
    public let family: ActivityFamily
    public let isFamilyLevel: Bool
    /// Phrases that mean this activity, lower case, any inflection (they are matched on word stems).
    public let aliases: [String]
}

/// The structured synonym and relationship dictionary. Data, not logic: the extractor and engine read it, and
/// a later semantic model can sit beside it without changing either.
public enum ActivityTaxonomy {
    private static func leaf(
        _ id: String,
        _ name: String,
        _ domain: ActivityDomain,
        _ family: ActivityFamily,
        _ aliases: [String]
    ) -> ActivityConcept {
        ActivityConcept(id: id, name: name, domain: domain, family: family, isFamilyLevel: false, aliases: aliases)
    }

    private static func familyConcept(
        _ id: String,
        _ name: String,
        _ domain: ActivityDomain,
        _ family: ActivityFamily,
        _ aliases: [String]
    ) -> ActivityConcept {
        ActivityConcept(id: id, name: name, domain: domain, family: family, isFamilyLevel: true, aliases: aliases)
    }

    public static let concepts: [ActivityConcept] = [
        // Fitness: cardio
        leaf(
            "running",
            "Running",
            .fitness,
            .cardio,
            [
                "run",
                "running",
                "jog",
                "jogging",
                "5k",
                "10k",
                "half marathon",
                "marathon",
                "couch to 5k",
                "c25k",
                "run a mile",
                "sprint",
                "sprints",
                "track workout"
            ]
        ),
        leaf("cycling", "Cycling", .fitness, .cardio, ["cycle", "cycling", "bike", "biking", "bike ride", "spin", "spinning"]),
        leaf("swimming", "Swimming", .fitness, .cardio, ["swim", "swimming", "laps", "pool"]),
        leaf("walking", "Walking", .fitness, .cardio, ["walk", "walking", "steps", "10000 steps", "daily steps", "hike", "hiking"]),
        familyConcept(
            "cardio",
            "Cardio",
            .fitness,
            .cardio,
            ["cardio", "cardiovascular", "conditioning", "endurance", "hiit", "stamina", "aerobic"]
        ),
        // Fitness: strength
        leaf(
            "gym",
            "Gym training",
            .fitness,
            .strength,
            [
                "gym",
                "go to the gym",
                "workout",
                "work out",
                "working out",
                "training session",
                "lift",
                "lifting",
                "weights",
                "weightlifting",
                "deadlift",
                "bench press",
                "squat",
                "squats"
            ]
        ),
        leaf(
            "muscle",
            "Building muscle",
            .fitness,
            .strength,
            ["build muscle", "gain muscle", "muscle", "muscles", "hypertrophy", "bulk", "bulking", "get stronger", "stronger", "get strong"]
        ),
        leaf(
            "calisthenics",
            "Calisthenics",
            .fitness,
            .strength,
            ["pushup", "pushups", "push up", "push ups", "pullup", "pullups", "pull up", "pull ups", "calisthenics", "plank", "planks"]
        ),
        familyConcept("strength", "Strength training", .fitness, .strength, ["strength training", "resistance training", "strength"]),
        // Fitness: mobility, sports
        leaf("yoga", "Yoga", .fitness, .mobility, ["yoga", "pilates", "vinyasa"]),
        leaf(
            "stretching",
            "Stretching",
            .fitness,
            .mobility,
            ["stretch", "stretching", "mobility", "flexibility", "foam roll", "foam rolling"]
        ),
        leaf("basketball", "Basketball", .fitness, .sports, ["basketball", "hoops", "shoot hoops"]),
        leaf("soccer", "Soccer", .fitness, .sports, ["soccer", "football practice", "futsal"]),
        leaf("tennis", "Tennis", .fitness, .sports, ["tennis", "pickleball", "badminton", "squash"]),
        leaf("climbing", "Climbing", .fitness, .sports, ["climb", "climbing", "bouldering"]),
        // Study
        leaf(
            "studying",
            "Studying",
            .study,
            .coursework,
            [
                "study",
                "studying",
                "finals",
                "final exams",
                "exam",
                "exams",
                "midterm",
                "midterms",
                "homework",
                "revise",
                "revision",
                "test prep",
                "assignments",
                "coursework",
                "lecture",
                "lectures",
                "class notes",
                "flashcards"
            ]
        ),
        leaf(
            "languages",
            "Language learning",
            .study,
            .languages,
            [
                "spanish",
                "french",
                "german",
                "japanese",
                "korean",
                "mandarin",
                "italian",
                "duolingo",
                "learn a language",
                "language learning",
                "vocabulary"
            ]
        ),
        // Programming
        leaf(
            "learn-code",
            "Learning a language",
            .programming,
            .coding,
            [
                "python",
                "swift",
                "javascript",
                "typescript",
                "rust",
                "java",
                "kotlin",
                "golang",
                "sql",
                "learn to code",
                "learn programming",
                "react"
            ]
        ),
        leaf(
            "coding",
            "Coding",
            .programming,
            .coding,
            [
                "code",
                "coding",
                "program",
                "programming",
                "leetcode",
                "side project",
                "hackathon",
                "open source",
                "build an app",
                "algorithms",
                "software"
            ]
        ),
        // Reading
        leaf(
            "reading",
            "Reading",
            .reading,
            .books,
            ["read", "reading", "book", "books", "pages", "novel", "novels", "chapter", "chapters", "audiobook", "audiobooks", "textbook"]
        ),
        // Writing
        leaf(
            "writing",
            "Writing",
            .writing,
            .writing,
            ["write", "writing", "journal", "journaling", "blog", "essay", "essays", "words", "story", "stories", "poem", "poems", "diary"]
        ),
        // Music, art
        leaf(
            "instrument",
            "Practicing an instrument",
            .music,
            .instruments,
            ["guitar", "piano", "violin", "drums", "ukulele", "bass", "instrument", "practice music", "sing", "singing", "vocals"]
        ),
        leaf(
            "drawing",
            "Drawing",
            .art,
            .drawing,
            ["draw", "drawing", "sketch", "sketching", "paint", "painting", "illustrate", "illustration", "art"]
        ),
        // Career, mindfulness, money
        leaf(
            "job-search",
            "Job search",
            .career,
            .jobSearch,
            ["apply", "applications", "job search", "interview", "interviews", "resume", "networking", "internship", "internships"]
        ),
        leaf("meditation", "Meditation", .mindfulness, .meditation, ["meditate", "meditation", "mindfulness", "breathwork", "breathe"]),
        leaf(
            "saving",
            "Saving money",
            .finance,
            .saving,
            ["save money", "saving", "savings", "budget", "budgeting", "invest", "investing"]
        ),
    ]

    public static let byID: [String: ActivityConcept] = Dictionary(uniqueKeysWithValues: concepts.map { ($0.id, $0) })

    /// The leaf concepts that belong to a family-level concept's family.
    public static func leaves(in family: ActivityFamily) -> [ActivityConcept] {
        concepts.filter { $0.family == family && !$0.isFamilyLevel }
    }

    /// Words that are noise in a commitment title. Never part of an activity.
    static let stopWords: Set<String> = [
        "a", "an", "the", "my", "to", "for", "of", "and", "or", "in", "on", "at", "more", "start", "starting", "try", "trying",
        "want", "get", "do", "i", "me", "be", "every", "each", "per", "daily", "weekly", "times", "time", "first", "new", "again", "some",
        "this",
        "that",
        "go", "going", "keep", "improve", "better", "learn", "practice", "hours", "hour", "minutes", "minute", "mins", "min", "day", "days",
        "week", "weeks",
    ]
}
