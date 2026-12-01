import Foundation

// How Milo reacts to things that really happened (ADR 0018).
//
// Pure and advisory: a moment goes in, a `MiloReaction` (a line, a pose, a haptic, a flourish) comes
// out. Nothing here reads or writes goals, progress, visibility or inventory. The reactions are
// encouraging only; there is no line about what was missed, how long someone was away or what they
// failed to do. `MiloCelebrationCopy.all` lists every sentence so a test can scan it for guilt words.

public enum MiloCelebrationMoment: Sendable, Hashable {
    case commitmentCompleted(title: String)
    /// A commitment's current period reached 25, 50, 75 or 100 percent.
    case progressMilestone(percent: Int)
    case circleChallengeCompleted(circleName: String?)
    case achievementEarned(title: String)
    case cosmeticUnlocked(name: String)
    case growthStageReached(name: String)
    /// The person is back after a break. Deliberately carries no information about the break.
    case welcomeBack
    /// A commitment that starts soon (`minutes` away).
    case upcomingCommitment(title: String, minutes: Int)
}

public enum MiloCelebrationCopy {
    public static let welcomeBack = [
        "Welcome back. I saved your seat.",
        "Good to see you. Shall we start small?",
        "There you are. Ready when you are.",
    ]
    public static let commitment = [
        "That one's done. Nice work.",
        "Another one finished. I noticed.",
        "You did that. It counts.",
    ]
    public static let progress: [Int: String] = [
        25: "A quarter of the way. A good start.",
        50: "Halfway there. Look at that.",
        75: "Three quarters done. Nearly there.",
        100: "All the way. That's a finish.",
    ]
    public static let circleChallenge = "Your circle finished it together."
    public static let genericAchievement = "That's a new badge for your shelf."
    public static let genericCosmetic = "Something new for the wardrobe."
    public static let genericGrowth = "I'm growing. Thank you."
    public static let genericUpcoming = "Something's coming up soon. No rush."

    /// Every fixed sentence, for review and for the guilt-word scan.
    public static var all: [String] {
        welcomeBack + commitment + Array(progress.values) + [
            circleChallenge, genericAchievement, genericCosmetic, genericGrowth, genericUpcoming,
        ]
    }

    /// Words that must never appear in Milo's reactions.
    public static let bannedWords = [
        "missed", "miss ", "failed", "fail", "behind", "lazy", "disappoint", "guilt", "ashamed", "shame", "should have",
        "again?", "streak lost", "lost your", "broke", "broken", "sad", "hungry", "starv", "neglect", "abandon", "gone for",
        "days since", "haven't", "havent", "where were", "forgot", "slacking", "give up", "too late", "punish",
    ]
}

public extension MiloMoments {
    /// Milo's reaction to something that really happened. `index` rotates between equivalent lines.
    static func celebrate(_ moment: MiloCelebrationMoment, index: Int = 0) -> MiloReaction {
        switch moment {
        case let .commitmentCompleted(title):
            let line = MiloCelebrationCopy.commitment[abs(index) % MiloCelebrationCopy.commitment.count]
            return MiloReaction(
                line: title.isEmpty ? line : "\(trimmed(title)) is done. Nice work.", cue: .celebrating, haptic: .success,
                flourish: .confetti
            )
        case let .progressMilestone(percent):
            let step = [25, 50, 75, 100].last { percent >= $0 } ?? 25
            return MiloReaction(
                line: MiloCelebrationCopy.progress[step], cue: step == 100 ? .proud : .encouraging,
                haptic: step == 100 ? .success : .light, flourish: step == 100 ? .confetti : .hop
            )
        case let .circleChallengeCompleted(name):
            let line = name.map { "\(trimmed($0)) finished it together. That's a team." } ?? MiloCelebrationCopy.circleChallenge
            return MiloReaction(line: line, cue: .excited, haptic: .success, flourish: .confetti)
        case let .achievementEarned(title):
            return MiloReaction(
                line: title.isEmpty ? MiloCelebrationCopy.genericAchievement : "\u{201C}\(trimmed(title))\u{201D} is yours.",
                cue: .proud, haptic: .success, flourish: .hop
            )
        case let .cosmeticUnlocked(name):
            return MiloReaction(
                line: name.isEmpty ? MiloCelebrationCopy.genericCosmetic : "A new \(trimmed(name).lowercased()) for me? Thank you.",
                cue: .excited, haptic: .light, flourish: .spin
            )
        case let .growthStageReached(name):
            return MiloReaction(
                line: name.isEmpty ? MiloCelebrationCopy.genericGrowth : "I'm a \(trimmed(name).lowercased()) now. We did that.",
                cue: .proud, haptic: .success, flourish: .hop
            )
        case .welcomeBack:
            return MiloReaction(
                line: MiloCelebrationCopy.welcomeBack[abs(index) % MiloCelebrationCopy.welcomeBack.count], cue: .waving,
                haptic: .light, flourish: .hop
            )
        case let .upcomingCommitment(title, minutes):
            let when = minutes <= 1 ? "now" : (minutes < 60 ? "in \(minutes) minutes" : "soon")
            return MiloReaction(
                line: title.isEmpty ? MiloCelebrationCopy.genericUpcoming : "\(trimmed(title)) is up \(when). No rush.",
                cue: .watching, haptic: nil, flourish: nil
            )
        }
    }

    /// Which percentage bucket (25, 50, 75, 100) a fraction has newly reached, or `nil`.
    /// `before` and `after` are 0...1 and `before` must be lower for there to be a milestone.
    static func milestoneCrossed(from before: Double, to after: Double) -> Int? {
        [100, 75, 50, 25].first { Double($0) / 100 <= after + 1e-9 && Double($0) / 100 > before + 1e-9 }
    }

    private static func trimmed(_ text: String) -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.count > 40 ? String(value.prefix(40)) + "…" : value
    }
}

public extension RuleBasedMiloProvider {
    /// Milo's reaction to a real event. Advisory: it returns words and a pose, and changes nothing.
    func reaction(to moment: MiloCelebrationMoment, index: Int = 0) -> MiloReaction {
        MiloMoments.celebrate(moment, index: index)
    }
}
