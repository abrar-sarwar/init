import Foundation

/// How InIt sounds in a notification: short, natural, like a friend. No emojis, no guilt, no corporate tone, no slang
/// put on for effect ("lock in" and the like), at most one exclamation mark (and the library uses none). Comparisons only
/// for people who chose competitive experiences.
///
/// Lines are picked deterministically from a seed (the goal and day, the circle and event), so the same notification
/// always reads the same, and consecutive days rotate instead of repeating. The server's copy (migration 0032) is
/// drawn from the same lines.
public enum NotificationVoice {
    public enum Moment: Sendable, Hashable {
        case goalReminder
        case goalReminderBehind
        case lastOneToday
        /// "week" or "month".
        case oneMoreThisPeriod(String)
        case circleActive
        case friendCheckedIn(name: String)
        case everyoneShowedUp
        case friendsGettingItDone(count: Int)
        case peopleMakingProgress
        /// Competitive only.
        case someoneCatchingUp
        case circleOnARoll
        case circleHalfway
        case achievement
        case anotherOneDone
        case streak(days: Int)
        case personalBest
        case allDoneToday
        case habitForming
        case sharedGoal
        case sharedGoalWith(name: String)
        case circleCloseToGoal(sessionsLeft: Int)
        case friendRequest(name: String)
        case friendRequestBody
        case friendAccepted(name: String)
        case newMessage(name: String)
        case focusStart
        case focusComplete(minutes: Int)
        case focusBack
        case focusReady
        case miloMissedYou
        case miloProud
        case miloNoticed
        case miloGrown
        case weeklySummary
    }

    /// Every line the library can produce for `moment`, for tests and for the developer screen.
    public static func lines(for moment: Moment, competitive: Bool = false) -> [String] {
        switch moment {
        case .goalReminder:
            [
                "Still time to get it in.",
                "Ready when you are.",
                "Make today count.",
                "One more thing to cross off.",
                "A good moment for it.",
                "Whenever you're ready.",
            ]
        case .goalReminderBehind:
            ["A little behind? You can still catch up.", "Still time to get it in."]
        case .lastOneToday:
            ["You've got one left today.", "One more thing to cross off."]
        case let .oneMoreThisPeriod(period):
            ["One more session this \(period).", "Just one left this \(period).", "One to go this \(period)."]
        case .circleActive:
            ["Your circle is active.", "Your circle is moving today.", "Better together, apparently."]
        case let .friendCheckedIn(name):
            ["\(name) just checked in.", "\(name) got one done.", "\(name) checked in."]
        case .everyoneShowedUp:
            ["Everyone showed up today.", "The whole circle showed up today."]
        case let .friendsGettingItDone(count):
            count == 1 ? ["One of your friends is getting it done."] :
                ["\(spelled(count).capitalizedFirst) of your friends are getting it done."]
        case .peopleMakingProgress:
            ["Your people are making progress.", "Your friends are on the move.", "Good things happening in your circle."]
        case .someoneCatchingUp:
            competitive ? ["Someone's catching up to you."] : ["Your circle is on a roll."]
        case .circleOnARoll:
            ["Your circle is on a roll.", "Better together, apparently."]
        case .circleHalfway:
            ["Your circle is halfway there.", "Halfway there, together."]
        case .achievement:
            ["That's a win.", "Look at you.", "You actually did it.", "Another one down."]
        case .anotherOneDone:
            ["That's another one done.", "Another one done.", "One more in the books."]
        case let .streak(days):
            ["\(spelled(days).capitalizedFirst) days of showing up.", "\(spelled(days).capitalizedFirst) days in a row."]
        case .personalBest:
            ["You hit a new personal best.", "That's a new personal best."]
        case .allDoneToday:
            ["All done for today."]
        case .habitForming:
            ["You're making this a habit."]
        case .sharedGoal:
            ["Same goal. Different people.", "You're not the only one."]
        case let .sharedGoalWith(name):
            ["You and \(name) are working toward the same thing."]
        case let .circleCloseToGoal(left):
            left == 1 ? ["One more session until your circle hits its goal."]
                : ["\(spelled(left).capitalizedFirst) more sessions until your circle hits its goal."]
        case let .friendRequest(name):
            ["\(name) sent you a friend request.", "\(name) wants to be friends on InIt."]
        case .friendRequestBody:
            ["Accept to see each other's progress.", "Say yes and you'll see each other's progress."]
        case let .friendAccepted(name):
            ["\(name) accepted your friend request.", "You and \(name) are friends now."]
        case let .newMessage(name):
            ["\(name) sent you a message."]
        case .focusStart:
            ["Time to focus.", "Distractions can wait."]
        case let .focusComplete(minutes):
            minutes > 0 ? ["That's \(minutes) minutes well spent.", "Session complete. Nicely done."]
                : ["Session complete. Nicely done."]
        case .focusBack:
            ["Back to it?"]
        case .focusReady:
            ["Your focus session is ready."]
        case .miloMissedYou:
            ["Milo missed you."]
        case .miloProud:
            ["Milo is proud of you.", "Someone's been busy."]
        case .miloNoticed:
            ["Milo noticed your progress.", "Milo has something for you."]
        case .miloGrown:
            ["Look what you've grown."]
        case .weeklySummary:
            ["Your week, in one place.", "Here's how your week went."]
        }
    }

    public static func line(for moment: Moment, seed: String, competitive: Bool = false) -> String {
        let options = lines(for: moment, competitive: competitive)
        return options[Int(stableHash(seed) % UInt64(options.count))]
    }

    /// Problems with a line, empty when it's fine. Used by tests over the whole library and over server copy.
    public static func violations(in text: String) -> [String] {
        var found: [String] = []
        if text.unicodeScalars.contains(where: isEmoji) {
            found.append("emoji")
        }
        if text.filter({ $0 == "!" }).count > 1 {
            found.append("more than one exclamation mark")
        }
        let lower = text.lowercased()
        for phrase in bannedPhrases where lower.contains(phrase) {
            found.append("guilt, pressure or forced slang: \(phrase)")
        }
        if text.count > 120 {
            found.append("too long")
        }
        return found
    }

    /// Wording that shames, counts what was missed, or manufactures urgency.
    static let bannedPhrases = [
        "you missed", "you failed", "failed to", "don't break", "don't lose", "lose your streak", "disappointed", "lazy",
        "falling behind", "you forgot", "last chance", "hurry", "act now", "we miss you", "you haven't", "shame",
        // Slang put on for effect.
        "lock in", "locked in", "no cap", "slay", "bestie", "let's gooo",
    ]

    static func isEmoji(_ scalar: Unicode.Scalar) -> Bool {
        // Pictographic code points that render as emoji. Plain symbols like digits and # carry the property too, so
        // they're only counted when they're presented as emoji.
        scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && scalar.value > 0x238C)
    }

    /// FNV-1a: stable across launches, unlike `Hasher`.
    static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xCBF29CE484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x00000100000001B3
        }
        return hash
    }

    static func spelled(_ number: Int) -> String {
        let words = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return number >= 0 && number < words.count ? words[number] : "\(number)"
    }
}

private extension String {
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
