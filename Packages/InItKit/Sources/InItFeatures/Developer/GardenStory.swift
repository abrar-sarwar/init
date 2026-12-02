#if DEBUG
    import InItCore
    import InItDesignSystem

    /// The onboarding garden's story, one step at a time, for Developer Tools. Built from the same
    /// mapping onboarding uses, so what's previewed is what onboarding draws.
    enum GardenStory: String, CaseIterable {
        case soil = "Bare soil"
        case carrying = "Milo brings a seed"
        case planted = "Seed planted"
        case sprout = "Sprout"
        case oneInterest = "One interest"
        case fourInterests = "Four interests"
        case allInterests = "Every interest"
        case goal = "First goal set"
        case friends = "Friends arrive"
        case together = "Growing together"
        case pod = "The pod forms"

        static let sampleInterests: [GoalCategory] = [.fitness, .reading, .music, .programming]

        var state: GardenState {
            func leaves(_ categories: [GoalCategory]) -> [GardenState.Leaf] {
                categories.map { OnboardingArt.leaf(for: $0) }
            }
            let four = leaves(Self.sampleInterests)
            switch self {
            case .soil, .carrying: return .empty
            case .planted: return GardenState(isPlanted: true)
            case .sprout: return GardenState(isPlanted: true, growth: GardenState.growth(forLeaves: 0))
            case .oneInterest: return GardenState(isPlanted: true, growth: GardenState.growth(forLeaves: 1), leaves: Array(four.prefix(1)))
            case .fourInterests: return GardenState(isPlanted: true, growth: GardenState.growth(forLeaves: 4), leaves: four)
            case .allInterests:
                let all = leaves(GoalCategory.interestOptions)
                return GardenState(isPlanted: true, growth: GardenState.growth(forLeaves: all.count), leaves: all)
            case .goal: return GardenState(isPlanted: true, growth: 0.8, leaves: four, hasBud: true, hasSupport: true)
            case .friends: return GardenState(isPlanted: true, growth: 0.86, leaves: four, hasBud: true, hasSupport: true, companions: 3)
            case .together:
                return GardenState(
                    isPlanted: true,
                    growth: 0.86,
                    leaves: four,
                    hasBud: true,
                    hasSupport: true,
                    companions: 3,
                    companionsTogether: true
                )
            case .pod:
                return GardenState(
                    isPlanted: true, growth: 1, leaves: four, hasBud: true, hasSupport: true, companions: 3, companionsTogether: true,
                    hasPod: true
                )
            }
        }

        var milo: MiloAnimationState {
            switch self {
            case .soil, .carrying: .carrying
            case .planted: .planting
            case .sprout: .watching
            case .oneInterest: .curious
            case .fourInterests: .flexing
            case .allInterests: .excited
            case .goal: .watering
            case .friends: .waving
            case .together: .proud
            case .pod: .celebrating
            }
        }
    }
#endif
