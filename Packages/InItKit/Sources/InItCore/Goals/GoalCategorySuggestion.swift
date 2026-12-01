import Foundation

public extension GoalCategory {
    /// The area a goal's name most likely belongs to, or `nil` when the name gives no clue.
    ///
    /// Used to pre-fill the area while someone types a new goal; they can always pick another.
    /// A word has to *start* with a key to count, so "happy" is not an app and "start" is not art.
    static func suggested(forTitle title: String) -> GoalCategory? {
        let words = title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty else { return nil }
        return suggestionKeys.first { _, keys in
            words.contains { word in keys.contains { word.hasPrefix($0) } }
        }?.category
    }

    /// In order of precedence: the first area with a matching word wins.
    private static let suggestionKeys: [(category: GoalCategory, keys: [String])] = [
        (.music, ["guitar", "piano", "drum", "sing", "violin", "instrument", "music", "song"]),
        (.reading, ["read", "book", "novel", "chapter"]),
        (.programming, ["code", "coding", "program", "python", "swift", "javascript", "leetcode"]),
        (
            .education,
            [
                "study",
                "exam",
                "class",
                "homework",
                "language",
                "spanish",
                "korean",
                "french",
                "japanese",
                "math",
                "course",
                "lesson",
                "revis"
            ]
        ),
        (.finance, ["save", "saving", "money", "budget", "debt", "invest"]),
        (.sports, ["football", "soccer", "tennis", "basketball", "golf", "cricket", "rugby", "hockey"]),
        (
            .fitness,
            [
                "run",
                "jog",
                "gym",
                "workout",
                "lift",
                "exercis",
                "fitness",
                "climb",
                "swim",
                "yoga",
                "walk",
                "step",
                "hik",
                "cycl",
                "bike",
                "stretch",
                "pushup",
                "plank",
                "squat",
                "marathon"
            ]
        ),
        (.sleep, ["sleep", "bed", "bedtime", "wake"]),
        (.wellness, ["meditat", "mindful", "journal", "breath", "hydrat"]),
        (.creative, ["draw", "sketch", "paint", "write", "writing", "design", "photo"]),
        (.relationships, ["call", "family", "friend", "mum", "mom", "dad"]),
    ]
}
