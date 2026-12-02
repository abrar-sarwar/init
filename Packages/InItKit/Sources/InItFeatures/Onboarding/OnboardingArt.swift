import CoreGraphics
import InItCore
import InItDesignSystem

/// How each interest is drawn in onboarding: its illustration, and the leaf it adds to the garden.
/// One place, so the tile and the leaf always agree.
enum OnboardingArt {
    /// The leaf an interest grows. Its tone and accent come from the interest itself, so the same
    /// interest is always the same leaf, whatever else is picked.
    static func leaf(for category: GoalCategory, slot: Int = -1) -> GardenState.Leaf {
        let index = GoalCategory.allCases.firstIndex(of: category) ?? 0
        return GardenState.Leaf(id: category.rawValue, tone: index, accent: accent(for: category), slot: slot)
    }

    static func accent(for category: GoalCategory) -> GardenPalette.Accent {
        switch category {
        case .fitness, .relationships: .tomato
        case .education, .finance, .sleep, .recovery: .mustard
        case .reading, .technology: .sky
        case .music, .programming: .plum
        case .creative, .hobby, .career, .sports: .terracotta
        case .personalProjects, .wellness, .habitReduction, .other: .sage
        }
    }

    /// The interests the screen leads with. The rest are a tap away under "More to grow".
    static let featured: [GoalCategory] = [
        .fitness, .reading, .education, .music, .creative, .hobby, .personalProjects, .wellness, .sleep,
    ]

    static var more: [GoalCategory] {
        GoalCategory.onboardingOptions.filter { !featured.contains($0) }
    }

    /// A short label for the tile. Most interests keep their own name; a few read better here.
    static func label(_ category: GoalCategory) -> String {
        switch category {
        case .hobby: "Cooking"
        case .personalProjects: "Side projects"
        case .habitReduction: "Habits"
        case .education: "Studying"
        default: category.displayName
        }
    }

    /// The goal's rhythm in a few words, when it says more than the target already does: chosen
    /// weekdays or every few days. "Every day" and "every week" are already in the target.
    static func rhythmNote(_ goal: Goal) -> String? {
        guard goal.target.cadence == .daily, let schedule = goal.schedule,
              schedule.hasRestDays || schedule.dayInterval != nil else { return nil }
        return CommitmentFormatter.schedule(goal, calendar: .autoupdatingCurrent)
    }

    /// Where Milo stands in the garden in each scene, as a fraction of its width.
    static func miloX(for scene: OnboardingScene) -> CGFloat {
        switch scene {
        case .meetMilo, .name, .username: 0.36
        case .interests, .firstGoal: 0.4
        case .appleHealth: 0.34
        case .circles, .participation, .friends, .habit: 0.3
        case .ready: 0.47
        }
    }
}
