import Foundation

/// The kinds of workout a goal can ask for. Raw values are stable: they are part of source ids.
public enum WorkoutCategory: String, CaseIterable, Sendable, Codable {
    case running
    case walking
    case cycling
    case swimming
    case strength
    case yoga

    public var title: String {
        switch self {
        case .running: "Running"
        case .walking: "Walking"
        case .cycling: "Cycling"
        case .swimming: "Swimming"
        case .strength: "Strength"
        case .yoga: "Yoga"
        }
    }

    public var symbolName: String {
        switch self {
        case .running: "figure.run"
        case .walking: "figure.walk"
        case .cycling: "bicycle"
        case .swimming: "figure.pool.swim"
        case .strength: "dumbbell"
        case .yoga: "figure.yoga"
        }
    }

    /// Words in a goal's title or unit that point at this kind of workout.
    var keywords: [String] {
        switch self {
        case .running: ["run", "jog"]
        case .walking: ["walk", "hike"]
        case .cycling: ["cycl", "bike", "biking", "ride"]
        case .swimming: ["swim"]
        case .strength: ["strength", "lift", "weights", "gym", "resistance"]
        case .yoga: ["yoga"]
        }
    }

    public static func detect(in text: String) -> WorkoutCategory? {
        let lowered = text.lowercased()
        return allCases.first { category in category.keywords.contains { lowered.contains($0) } }
    }
}

/// How widely a source's numbers may travel. Raw Health samples never leave the device in any case;
/// this decides whether a *derived* number may be used in a shared or competitive setting.
public enum TrackingSharing: Sendable, Hashable {
    /// Fine to compare between friends when everyone has agreed to it (steps, distance, workouts).
    case competitiveEligible
    /// May count toward a shared total or a completion tick, never a ranking.
    case collectiveOnly
    /// Personal. Only a done / not-done outcome can be shared, never the number or a ranking.
    case personalOnly
}

/// The single place that says which sources suit which commitment, what each needs from the person
/// and how far its numbers may be shared. Views and view models ask here; nothing else decides.
public enum TrackingRegistry {
    public static func sharing(of source: TrackingSourceID) -> TrackingSharing {
        switch source {
        case .healthSleep, .healthActiveEnergy, .healthStandHours, .healthRingMove, .healthRingStand:
            // Sleep and energy rankings reward deprivation and restriction; stand hours are a ring, not a contest.
            .personalOnly
        case .insightRestingHeartRate, .insightHeartRateVariability, .insightCardioFitness:
            // Body readings are for the person alone, in every setting.
            .personalOnly
        case .healthMindfulMinutes, .healthExerciseMinutes, .healthRingExercise, .healthRingsClosed, .focusTimer:
            .collectiveOnly
        default:
            .competitiveEligible
        }
    }

    /// Optional private readings. Never read, requested or shown until the person turns each one on.
    public static let personalInsightSources: [TrackingSourceID] = [
        .insightRestingHeartRate, .insightHeartRateVariability, .insightCardioFitness,
    ]

    /// Sources that need an explicit switch before anything is read. Everything else is on until the
    /// person turns it off for that integration.
    public static func isOptIn(_ source: TrackingSourceID) -> Bool {
        personalInsightSources.contains(source)
    }

    public static func isEnabledByDefault(_ source: TrackingSourceID) -> Bool {
        !isOptIn(source)
    }

    /// The one Health reading onboarding offers as its own, optional switch: sleep. It is never part of
    /// the request unless a chosen commitment is a sleep commitment or the person turns the switch on.
    public static let onboardingOptionalHealthSource: TrackingSourceID = .healthSleep

    /// What onboarding asks Apple Health for, and nothing else: the readings the chosen commitments
    /// use (`commitmentSources`: each commitment's Health source from `suitableSources`), once each,
    /// in order, plus sleep only when `includeSleep` (the person turned the optional Sleep row on).
    /// Optional personal insights are never part of it. Empty means no Health prompt at all.
    public static func onboardingHealthRequest(
        commitmentSources: [TrackingSourceID],
        includeSleep: Bool
    ) -> [TrackingSourceID] {
        var seen = Set<TrackingSourceID>()
        let wanted = commitmentSources + (includeSleep ? [onboardingOptionalHealthSource] : [])
        return wanted.filter { source in
            TrackingSource.source(source)?.permission == .health && !isOptIn(source) && seen.insert(source).inserted
        }
    }

    public static func isCompetitiveEligible(_ source: TrackingSourceID) -> Bool {
        sharing(of: source) == .competitiveEligible
    }

    /// Plain-language reason shown before the system Health sheet. No jargon, no "HealthKit".
    public static func permissionReason(for source: TrackingSourceID) -> String {
        switch source {
        case .healthSteps: "InIt reads your daily steps so Milo can tick this off when you reach your goal."
        case .healthSleep: "InIt reads when you were asleep so this can update itself. It stays on your phone."
        case .healthActiveEnergy: "InIt reads the active energy you burn so this can update itself."
        case .healthExerciseMinutes: "InIt reads your exercise minutes so this can update itself."
        case .healthFlightsClimbed: "InIt reads the flights of stairs you climb so this can update itself."
        case .healthStandHours: "InIt reads your stand hours so this can update itself."
        case .healthMindfulMinutes: "InIt reads your mindful minutes so this can update itself."
        case .healthRingMove, .healthRingExercise, .healthRingStand, .healthRingsClosed:
            "InIt reads your daily Activity ring progress so this can update itself. Nothing is changed in Health."
        case .insightRestingHeartRate, .insightHeartRateVariability, .insightCardioFitness:
            "InIt reads this one measure only to show you how your last week compares with your own usual. Only you see it."
        case .healthDistance, .healthCyclingDistance, .healthSwimmingDistance:
            "InIt reads the distance you cover so this can update itself."
        default: "InIt reads your workouts so this can update itself."
        }
    }

    private static func mentionsRings(_ text: String) -> Bool {
        text.lowercased().split { !$0.isLetter }.contains { $0 == "ring" || $0 == "rings" }
    }

    /// Sources that can feed a commitment. Empty means manual check-ins only.
    /// `hint` is the commitment's title, used only to pick between kinds of workout or distance.
    public static func suitableSources(metric: GoalMetric, category: GoalCategory, hint: String = "") -> [TrackingSourceID] {
        let active = category == .fitness || category == .sports
        let mindful = category == .wellness
        let workout = WorkoutCategory.detect(in: "\(hint) \(metric.unitLabel)")
        switch metric {
        case .duration:
            var result: [TrackingSourceID] = category == .sleep ? [.healthSleep] : [.focusTimer]
            if active {
                result += [.healthWorkoutMinutes, .healthExerciseMinutes]
            }
            if mindful || hint.lowercased().contains("medit") || hint.lowercased().contains("mindful") {
                result.append(.healthMindfulMinutes)
            }
            return result
        case let .count(unit):
            let lowered = unit.lowercased()
            if lowered.contains("step") {
                return [.healthSteps]
            }
            if lowered.contains("flight") || lowered.contains("floor") {
                return [.healthFlightsClimbed]
            }
            if lowered.contains("stand") {
                return [.healthStandHours]
            }
            guard active else { return [] }
            let specific = workout.map { [TrackingSourceID.healthWorkouts(of: $0)] } ?? []
            return specific + [.healthWorkouts, .gymAttendance]
        case let .quantity(unit):
            let lowered = unit.lowercased()
            if lowered.contains("step") {
                return [.healthSteps]
            }
            if lowered.contains("kcal") || lowered.contains("calor") {
                return active ? [.healthActiveEnergy] : []
            }
            guard TrackingImporter.distanceFactor(unit) != nil else { return [] }
            switch workout {
            case .cycling: return [.healthCyclingDistance]
            case .swimming: return [.healthSwimmingDistance]
            default: return [.healthDistance]
            }
        case .completion:
            if Self.mentionsRings(hint) {
                return [.healthRingsClosed]
            }
            guard active else { return mindful ? [.healthMindfulMinutes] : [] }
            let specific = workout.map { [TrackingSourceID.healthWorkouts(of: $0)] } ?? []
            return specific + [.healthWorkouts, .gymAttendance]
        }
    }
}
