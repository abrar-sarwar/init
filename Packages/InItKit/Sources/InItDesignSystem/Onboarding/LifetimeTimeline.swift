import Foundation

/// The pacing of the time-lapse that ends onboarding: seven stages across one year (Day 1, 7, 30, 66, 100, 180, 365), from Day 1
/// to Day 365, narrated by Milo as it plays. Pure and deterministic: given how long the sequence has been running, it says what "age"
/// the scene is at, which day to show, and when each beat (haptics, messages, the button) lands.
/// Nothing here animates by itself, so an interrupted sequence resumes exactly where the clock says.
///
/// `age` is the scene's one continuous input: 0 is Day 1 and 6 is Day 365, with the
/// whole numbers in between landing on the other milestones.
public struct TimelapseTimeline: Sendable, Equatable {
    public struct Milestone: Sendable, Equatable {
        public let day: Double
        /// What VoiceOver hears as this milestone arrives.
        public let spoken: String
    }

    public static let milestones: [Milestone] = [
        Milestone(day: 1, spoken: "Day 1. Your plant, with Milo beside it in the early dark."),
        Milestone(day: 7, spoken: "Day 7. The plant grows and the first light comes up."),
        Milestone(day: 30, spoken: "Day 30. Friends arrive with plants of their own."),
        Milestone(day: 66, spoken: "Day 66. A healthy young tree."),
        Milestone(day: 100, spoken: "Day 100. Flowers and more plants nearby."),
        Milestone(day: 180, spoken: "Day 180. The camera pulls back on a small garden community."),
        Milestone(day: 365, spoken: "Day 365. A tall tree and a flourishing garden in golden light. An illustration of what could be."),
    ]

    /// A title card: one short, inspiring line over the picture, like the opening of a film. These
    /// are not facts or claims, only the feeling of setting out. `milestone` is the stage that brings
    /// it in; it holds until the next card replaces it.
    public struct Narration: Sendable, Equatable {
        public let milestone: Int
        public let line: String
    }

    public static let narration: [Narration] = [
        Narration(milestone: 0, line: "Every adventure begins with a seed."),
        Narration(milestone: 2, line: "Keep showing up."),
        Narration(milestone: 4, line: "Bring your people along."),
        Narration(milestone: 6, line: "Look how far you could go."),
    ]

    /// The title card for `age`.
    public func narration(atAge age: Double) -> String? {
        let stage = Int((age + 0.0001).rounded(.down))
        return Self.narration.last(where: { $0.milestone <= stage })?.line
    }

    public let reduceMotion: Bool
    /// Seconds before the first move, and for each of the six steps between milestones.
    let leadIn: Double
    let steps: [Double]

    public init(reduceMotion: Bool = false) {
        self.reduceMotion = reduceMotion
        leadIn = reduceMotion ? 0.3 : 0.4
        // Day 1 to 7 arrives at 2 s, Day 30 at 4 s, Day 66 at 6 s, Day 180 at 9 s, Day 365 at 11 s
        // (default). Day 100 is just a point on the way.
        steps = reduceMotion ? Array(repeating: 0.9, count: 6) : [1.6, 2.0, 2.0, 1.4, 1.6, 2.0]
    }

    /// When the time-lapse finishes growing, in seconds from its start.
    public var growthDuration: Double {
        leadIn + steps.reduce(0, +)
    }

    /// "Imagine where you could be one year from now." is the Day 365 narration, which arrives with
    /// the last milestone; this is when the closing words begin.
    public var firstMessageAt: Double {
        growthDuration + (reduceMotion ? 0.5 : 1.2)
    }

    /// "Good things grow together." then "Your journey starts today." and Milo waves.
    public var secondMessageAt: Double {
        firstMessageAt + (reduceMotion ? 0.9 : 1.1)
    }

    /// "I'm InIt" appears. Nothing before this moment can be tapped.
    public var buttonAt: Double {
        secondMessageAt + (reduceMotion ? 0.8 : 1.3)
    }

    /// When milestone `index` (1...6) is reached. Milestone 0 is the start.
    public func arrival(of index: Int) -> Double {
        guard index > 0 else { return 0 }
        return leadIn + steps.prefix(index).reduce(0, +)
    }

    /// The scene's age at `time` seconds in: 0...6, easing into each milestone.
    public func age(at time: Double) -> Double {
        guard time > leadIn else { return 0 }
        var start = leadIn
        for (index, length) in steps.enumerated() {
            if time < start + length {
                let fraction = (time - start) / length
                // Reduced motion changes quickly and then holds, so each milestone is a still picture.
                let eased = reduceMotion ? Self.smooth(min(1, fraction / 0.35)) : Self.smooth(fraction)
                return Double(index) + eased
            }
            start += length
        }
        return Double(steps.count)
    }

    /// The day the counter shows at `age`: it grows geometrically between milestones, so each
    /// leg feels like a similar leap.
    public static func day(atAge age: Double) -> Double {
        let clamped = min(Double(milestones.count - 1), max(0, age))
        let lower = Int(clamped.rounded(.down))
        guard lower < milestones.count - 1 else { return milestones[lower].day }
        let fraction = clamped - Double(lower)
        let a = log(milestones[lower].day), b = log(milestones[lower + 1].day)
        return exp(a + (b - a) * fraction)
    }

    /// The counter's text: "Day 7", "Day 100", "Day 365".
    public static func dayText(atAge age: Double) -> String {
        let value = day(atAge: age).rounded()
        // Land exactly on a milestone's own number once it is within rounding of it.
        let day = Int(max(1, value))
        return "Day " + day.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
    }

    /// The milestone the scene has reached at `age`.
    public static func milestoneIndex(atAge age: Double) -> Int {
        min(milestones.count - 1, max(0, Int((age + 0.0001).rounded(.down))))
    }

    public static func smooth(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }
}
