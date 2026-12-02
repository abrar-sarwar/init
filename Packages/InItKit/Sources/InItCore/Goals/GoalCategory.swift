import Foundation

/// The broad area of life a goal belongs to. InIt is deliberately not fitness-only.
public enum GoalCategory: String, CaseIterable, Sendable, Codable, Identifiable {
    case fitness
    case sports
    case education
    case programming
    case technology
    case career
    case finance
    case creative
    case music
    case reading
    case hobby
    case personalProjects
    case sleep
    case wellness
    case habitReduction
    case recovery
    case relationships
    case other

    public var id: String {
        rawValue
    }

    /// Human-readable name. Localization is deferred to a later phase.
    public var displayName: String {
        switch self {
        case .fitness: "Fitness"
        case .sports: "Sports"
        case .education: "Education"
        case .programming: "Programming"
        case .technology: "Technology"
        case .career: "Career"
        case .finance: "Finance"
        case .creative: "Creative"
        case .music: "Music"
        case .reading: "Reading"
        case .hobby: "Cooking"
        case .personalProjects: "Side projects"
        case .sleep: "Sleep"
        case .wellness: "Wellness"
        case .habitReduction: "Habit reduction"
        case .recovery: "Recovery"
        case .relationships: "Relationships"
        case .other: "Other"
        }
    }

    /// SF Symbol name used by the presentation layer. Kept here so every surface agrees.
    public var symbolName: String {
        switch self {
        case .fitness: "figure.run"
        case .sports: "sportscourt"
        case .education: "book"
        case .programming: "chevron.left.forwardslash.chevron.right"
        case .technology: "cpu"
        case .career: "briefcase"
        case .finance: "banknote"
        case .creative: "paintpalette"
        case .music: "music.note"
        case .reading: "books.vertical"
        case .hobby: "puzzlepiece"
        case .personalProjects: "hammer"
        case .sleep: "moon.zzz"
        case .wellness: "heart"
        case .habitReduction: "leaf"
        case .recovery: "sun.horizon"
        case .relationships: "person.2"
        case .other: "star"
        }
    }

    /// A short, friendly example used in pickers and empty states.
    public var exampleGoal: String {
        switch self {
        case .fitness: "Run 3 times a week"
        case .sports: "Climb twice a week"
        case .education: "Study 10 hours a week"
        case .programming: "Ship a side project"
        case .technology: "Learn one new tool a month"
        case .career: "Apply to 5 internships weekly"
        case .finance: "Save $500 a month"
        case .creative: "Sketch every day"
        case .music: "Practice guitar 20 min daily"
        case .reading: "Read 12 books this year"
        case .hobby: "Cook something new weekly"
        case .personalProjects: "Finish the van build"
        case .sleep: "In bed by 11pm"
        case .wellness: "Meditate 10 minutes daily"
        case .habitReduction: "Under 2 hours of screen time"
        case .recovery: "Stay nicotine-free"
        case .relationships: "Call family every Sunday"
        case .other: "Something that matters to you"
        }
    }

    /// Categories that commonly hold sensitive personal information. Goals in these categories
    /// default to private visibility and are never eligible for competitive mechanics.
    public var isSensitiveByDefault: Bool {
        switch self {
        case .finance, .habitReduction, .wellness, .recovery, .sleep: true
        default: false
        }
    }

    /// Categories offered as interests everywhere in the app (everything except the catch-all).
    public static var interestOptions: [GoalCategory] {
        allCases.filter { $0 != .other }
    }

    /// Categories no longer offered on the onboarding "What do you want to grow?" screen. They stay
    /// in the model: goals, profiles and drafts that already use them are untouched, and the
    /// profile editor and circles still list them.
    public static let retiredFromOnboarding: Set<GoalCategory> = [.finance, .programming, .recovery, .career, .technology]

    /// What the onboarding interest screen offers.
    public static var onboardingOptions: [GoalCategory] {
        interestOptions.filter { !retiredFromOnboarding.contains($0) }
    }
}
