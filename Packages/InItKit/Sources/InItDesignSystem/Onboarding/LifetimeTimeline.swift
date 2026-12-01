import Foundation

/// The pacing of the time-lapse that ends onboarding: seven milestones, from Day 1 to a billion
/// days. Pure and deterministic: given how long the sequence has been running, it says what "age"
/// the scene is at, which day to show, and when each beat (haptics, messages, the button) lands.
/// Nothing here animates by itself, so an interrupted sequence resumes exactly where the clock says.
///
/// `age` is the scene's one continuous input: 0 is Day 1 and 6 is the billion-day reveal, with the
/// whole numbers in between landing on the other milestones.
public struct TimelapseTimeline: Sendable, Equatable {
    public struct Milestone: Sendable, Equatable {
        public let day: Double
        /// What VoiceOver hears as this milestone arrives.
        public let spoken: String
    }

    public static let milestones: [Milestone] = [
        Milestone(day: 1, spoken: "Day 1. A small, healthy tree, and a few friends nearby."),
        Milestone(day: 5, spoken: "Day 5. The tree is taller, and Milo waters it."),
        Milestone(day: 10, spoken: "Day 10. Fuller branches, and the first pea pods."),
        Milestone(day: 30, spoken: "Day 30. A fuller canopy, and small communities forming."),
        Milestone(day: 100, spoken: "Day 100. A big, established tree with a garden around it."),
        Milestone(day: 1000, spoken: "Day 1,000. A thriving village of Milos."),
        Milestone(day: 1_000_000_000, spoken: "Day 1,000,000,000. Imagine the possibilities: an enormous pea tree and hundreds of Milos."),
    ]

    public let reduceMotion: Bool
    /// Seconds before the first move, and for each of the six steps between milestones.
    let leadIn: Double
    let steps: [Double]

    public init(reduceMotion: Bool = false) {
        self.reduceMotion = reduceMotion
        leadIn = reduceMotion ? 0.3 : 0.5
        steps = reduceMotion ? Array(repeating: 0.9, count: 6) : [1.1, 1.0, 1.1, 1.3, 1.5, 2.4]
    }

    /// When the time-lapse finishes growing, in seconds from its start.
    public var growthDuration: Double {
        leadIn + steps.reduce(0, +)
    }

    /// "Big things grow from small beginnings." begins to appear.
    public var firstMessageAt: Double {
        growthDuration + (reduceMotion ? 0.4 : 0.9)
    }

    /// "Your journey starts today." begins to appear, and Milo waves.
    public var secondMessageAt: Double {
        firstMessageAt + (reduceMotion ? 1.1 : 1.7)
    }

    /// "I'm InIt" appears. Nothing before this moment can be tapped.
    public var buttonAt: Double {
        secondMessageAt + (reduceMotion ? 0.8 : 1.0)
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

    /// The counter's text: "Day 5", "Day 1,000", "Day 1,000,000,000".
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
