import Foundation

public extension GoalSuggestion {
    /// Puts the person's own words on a suggestion without letting the words and the target disagree.
    ///
    /// Milo shapes what someone typed ("Walk 8000 steps a day") into a proposal with its own amount (6,000 steps). Keeping
    /// the person's words as the title while the target stays Milo's amount showed "Walk 8000 steps a day" next to
    /// "0 / 6,000 steps". So: an amount in the words that fits the suggestion's unit (steps, pages, minutes, hours...)
    /// becomes the proposed amount; an amount the suggestion cannot honour (a number with another unit) keeps Milo's own
    /// title, which states the amount that is really being tracked; words without any such amount are kept as typed.
    func adopting(words: String) -> GoalSuggestion {
        let typed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let quantity = Self.firstQuantity(in: typed) else {
            var result = self
            result.title = typed
            return result
        }
        guard let amount = amount(for: quantity), amount > 0 else {
            // A number the target cannot express: say what is tracked, in Milo's wording.
            return self
        }
        return GoalSuggestion(
            id: id, title: typed, category: category, metric: metric, cadence: cadence,
            options: Self.options(for: metric, around: amount), suggested: amount
        )
    }

    /// The suggestion's amount, in its own display unit, for a typed number and unit; `nil` when the unit does not match.
    private func amount(for quantity: (value: Double, unit: String)) -> Double? {
        let unit = quantity.unit
        switch metric {
        case .completion:
            return nil
        case .duration:
            if ["minute", "minutes", "min", "mins"].contains(unit) {
                return quantity.value
            }
            if ["hour", "hours", "hr", "hrs"].contains(unit) {
                return quantity.value * 60
            }
            return nil
        case let .count(label), let .quantity(label):
            let plural = label.lowercased()
            return unit == plural || unit == Self.singular(plural) ? quantity.value : nil
        }
    }

    /// Unit words that make a typed number an amount ("8000 steps", "30 min", "2 hours"): anything else (a year, a
    /// version, "5k") is not a target.
    private static let unitWords: Set<String> = [
        "steps", "step", "pages", "page", "minutes", "minute", "min", "mins", "hours", "hour", "hr", "hrs", "km", "miles", "mile",
        "glasses", "glass", "times", "sessions", "session", "reps", "words", "chapters", "chapter", "workouts", "workout", "runs",
        "run", "cups", "liters", "litres", "calories", "kcal",
    ]

    private static func firstQuantity(in text: String) -> (value: Double, unit: String)? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d[\d,]*(?:\.\d+)?)\s*([A-Za-z]+)"#) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            guard let numberRange = Range(match.range(at: 1), in: text), let unitRange = Range(match.range(at: 2), in: text) else {
                continue
            }
            let unit = text[unitRange].lowercased()
            guard unitWords.contains(unit), let value = Double(text[numberRange].replacingOccurrences(of: ",", with: "")) else {
                continue
            }
            return (value, unit)
        }
        return nil
    }
}

/// The shape a goal's own words describe: "Walk 10,000 steps every day" is 10,000 steps, daily;
/// "Gym 3 times a week" is 3 sessions, weekly; "Read 20 pages" is 20 pages (daily unless the words
/// say otherwise). Pure, so the editor and onboarding infer the same thing. `nil` when the words name
/// no amount InIt can measure: the goal stays a simple check-off.
public struct TypedGoalShape: Sendable, Hashable {
    public let metric: GoalMetric
    /// In the metric's display unit (minutes for a duration).
    public let amount: Double
    public let cadence: GoalCadence

    public static func infer(from words: String) -> TypedGoalShape? {
        let text = words.lowercased()
        guard let match = firstAmount(in: text) else { return nil }
        let unit = match.unit
        let metric: GoalMetric
        var amount = match.value
        switch unit {
        case "minutes", "minute", "min", "mins":
            metric = .duration
        case "hours", "hour", "hr", "hrs":
            metric = .duration
            amount *= 60
        case "steps", "step":
            metric = .quantity(unitLabel: "steps")
        case "km", "miles", "mile":
            metric = .quantity(unitLabel: unit == "km" ? "km" : "miles")
        case "times", "sessions", "session":
            metric = .count(unitLabel: "sessions")
        default:
            metric = .count(unitLabel: unit.hasSuffix("s") ? unit : unit + "s")
        }
        let cadence: GoalCadence = if text.range(
            of: #"\b(a|per|each|every|/)\s*week\b|\bweekly\b|\bthis week\b"#,
            options: .regularExpression
        ) != nil {
            .weekly
        } else if text.range(of: #"\b(a|per|each|every|/)\s*month\b|\bmonthly\b"#, options: .regularExpression) != nil {
            .monthly
        } else if metric == .count(unitLabel: "sessions") {
            // "Gym 3 times" with no period most often means a week.
            .weekly
        } else {
            .daily
        }
        guard amount > 0 else { return nil }
        return TypedGoalShape(metric: metric, amount: amount, cadence: cadence)
    }

    /// The first number followed by a unit InIt can measure. "10k steps" is 10,000.
    static func firstAmount(in text: String) -> (value: Double, unit: String)? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d[\d,]*(?:\.\d+)?)(k?)\s*([a-z]+)"#) else { return nil }
        let units: Set<String> = [
            "steps", "step", "pages", "page", "minutes", "minute", "min", "mins", "hours", "hour", "hr", "hrs", "km", "miles", "mile",
            "glasses", "glass", "times", "sessions", "session", "chapters", "chapter", "workouts", "workout", "runs", "run",
        ]
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            guard let numberRange = Range(match.range(at: 1), in: text), let kRange = Range(match.range(at: 2), in: text),
                  let unitRange = Range(match.range(at: 3), in: text) else { continue }
            let unit = String(text[unitRange])
            guard units.contains(unit), var value = Double(text[numberRange].replacingOccurrences(of: ",", with: "")) else { continue }
            if !text[kRange].isEmpty {
                value *= 1000
            }
            return (value, unit)
        }
        return nil
    }
}
