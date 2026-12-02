import Foundation

// Milo's local interaction engine.
//
// Onboarding (and any other scripted moment) tells the engine what just happened; the engine
// answers with what Milo says, how he looks, and whether there is a haptic or a visual flourish.
// It is deterministic, offline and free: no model call is ever made for these lines.
//
// The engine only decides presentation. It never validates a username, saves a goal or signs
// anyone in; the caller does that and reports the outcome as an event.

/// The scenes of onboarding, in order. Milo's introduction and sign-in come before these on the
/// welcome screen; choosing a commitment and its rhythm is part of `firstGoal`. `appleHealth`
/// follows it for everyone, whatever they picked: the step is offered, never assumed and never
/// skipped.
public enum OnboardingScene: String, Sendable, Codable, CaseIterable, Identifiable {
    case meetMilo
    /// "What should I call you?" Only the name; the username is the next scene.
    case name
    /// "Pick a username": checked live for availability.
    case username
    case interests
    case firstGoal
    case appleHealth
    case circles
    /// "Who are you growing with?": optional, and never asks for contacts on its own.
    case friends
    /// The standalone habit-education screen is gone: its story is told inside the ending now. Kept
    /// so an onboarding saved by an earlier build still loads; it resumes at the ending.
    case habit
    case ready
    /// How someone wants to grow is now chosen inside `circles`. Kept so an onboarding saved by an
    /// earlier build still loads; it resumes at `circles`.
    case participation

    /// The scenes people actually move through, in order.
    public static let flow: [OnboardingScene] = [
        .meetMilo,
        .name,
        .username,
        .interests,
        .firstGoal,
        .appleHealth,
        .circles,
        .ready
    ]

    public var id: String {
        rawValue
    }

    /// Where the scene stands in the flow. A retired scene stands where it now lives.
    public var index: Int {
        Self.flow.firstIndex(of: self == .participation ? .circles : (self == .habit || self == .friends) ? .ready : self) ?? 0
    }

    public var next: OnboardingScene? {
        index + 1 < Self.flow.count ? Self.flow[index + 1] : nil
    }

    public var previous: OnboardingScene? {
        index > 0 ? Self.flow[index - 1] : nil
    }
}

/// How Milo looks while reacting. Names match the mascot renderer's animation states one for one;
/// the renderer maps them by raw value, so the domain stays free of any drawing code.
public enum MiloCue: String, Sendable, Codable, CaseIterable {
    case idle
    case happy
    case curious
    case thinking
    case excited
    case celebrating
    case focused
    case sleepy
    case surprised
    case encouraging
    case concerned
    case waving
    case listening
    case proud
    case relaxed
    case sitting
    case watering
    case carrying
    case planting
    case watching
    case flexing
    case grooving
}

public enum MiloHaptic: String, Sendable, Codable {
    case selection
    /// A gentle thud for growth the person can see (a bud opening, the plant getting taller).
    case soft
    case light
    case medium
    case heavy
    case success
    case warning
}

/// A one-off visual flourish that goes with a reaction. The view decides how to draw it.
public enum MiloFlourish: String, Sendable, Codable {
    case hop
    case spin
    case hatDrop
    case adjustGlasses
    case musicNotes
    case confetti
}

public enum UsernameProblem: Sendable, Hashable {
    case taken
    case invalid
    /// Availability could not be checked (offline, server error). Never reported as available.
    case unverifiable
}

public enum OnboardingEvent: Sendable, Hashable {
    case sceneAppeared(OnboardingScene)
    /// The opening lines of a scene are stepped through one at a time.
    case dialogueAdvanced(OnboardingScene, line: Int)
    case nameEntered(String)
    case usernameChecking
    case usernameValidated(String)
    case usernameRejected(UsernameProblem)
    case interestSelected(GoalCategory, total: Int)
    case interestDeselected(GoalCategory, total: Int)
    case goalSelected(title: String)
    case commitmentSuggested(summary: String)
    case commitmentChanged(summary: String)
    case goalSaved(title: String)
    case goalCleared
    case cosmeticEquipped(slot: CosmeticSlot, id: String, name: String)
    case participationSelected(ParticipationPreference)
    case continuePressed(OnboardingScene)
    case validationFailed(String)
    case onboardingCompleted
}

/// What Milo does in response to an event.
public struct MiloReaction: Sendable, Hashable {
    /// What Milo says. `nil` leaves the current line on screen.
    public var line: String?
    public var cue: MiloCue
    public var haptic: MiloHaptic?
    public var flourish: MiloFlourish?

    public init(line: String? = nil, cue: MiloCue, haptic: MiloHaptic? = nil, flourish: MiloFlourish? = nil) {
        self.line = line
        self.cue = cue
        self.haptic = haptic
        self.flourish = flourish
    }
}

/// Every line Milo can say during onboarding, in one place so it can be reviewed and localised.
/// Lines are templates: `{name}` and friends are filled in by the engine.
public enum MiloScript {
    /// The lines a scene opens with, in order. Most scenes have one.
    public static func opening(_ scene: OnboardingScene) -> [MiloReaction] {
        switch scene {
        case .meetMilo:
            [
                MiloReaction(line: "Hey! I'm Milo.", cue: .waving, haptic: .light, flourish: .hop),
                MiloReaction(line: "I'm here to help you grow, one little step at a time.", cue: .happy),
            ]
        case .name:
            [MiloReaction(line: "What should I call you?", cue: .curious)]
        case .username:
            [MiloReaction(line: "Now pick a username. It's how friends will find you.", cue: .happy)]
        case .interests:
            [MiloReaction(line: "What should we grow?", cue: .watching)]
        case .firstGoal:
            [MiloReaction(line: "What would you like to start growing?", cue: .curious)]
        case .appleHealth:
            [MiloReaction(line: "I can keep count while you get on with it.", cue: .watching)]
        case .circles, .participation:
            [
                MiloReaction(line: "Growing on your own is great...", cue: .sitting),
                MiloReaction(line: "Things are better with your people.", cue: .excited, haptic: .light),
            ]
        case .friends:
            [MiloReaction(line: "Know someone you'd like to grow with?", cue: .curious)]
        case .ready, .habit:
            [
                MiloReaction(line: "Look what we've started.", cue: .watching),
                MiloReaction(line: "We're in it together.", cue: .proud, haptic: .light),
            ]
        }
    }

    /// Said when an interest is picked for the first time, for the interests that have a line of
    /// their own. Milo reacts to every pick with a gesture; he only speaks now and then.
    public static let interestLines: [GoalCategory: String] = [
        .fitness: "Getting stronger? I'm in.",
        .education: "Let's make time for it.",
        .programming: "We're building something.",
        .reading: "Ooh, what are we reading?",
        .music: "Now we've got a soundtrack.",
        .creative: "Let's make something.",
        .sleep: "Rest is growing too.",
        .finance: "Small amounts add up.",
        .relationships: "The people are the best part.",
    ]
    public static let manyInterests = "A little bit of everything. I like it."

    public static let firstInterest = "That's a good one!"
    public static let secondInterest = "We've got plenty to explore."
    public static let moreInterests = [
        "Sounds like we're going to stay busy.",
        "Ooh, {interest}. Good pick.",
        "I like where this is going.",
    ]
    public static let interestRemoved = "No problem. Fewer is fine too."
    public static let noInterests = "Pick at least one so I know where to start."
    public static let greeting = "Nice to meet you, {name}!"
    public static let usernameChecking = "Let me check that one..."
    public static let usernameFree = "@{handle} is all yours."
    public static let usernameTaken = "Someone already has that one. Try a little twist?"
    public static let usernameInvalid = "Usernames are 3 to 20 letters, numbers, dots or underscores."
    public static let usernameUnverifiable = "I couldn't check that just now. Give it another try in a moment."
    public static let goalChosen = "{title}. I like it."
    public static let commitmentOffer = "Let's make it easy to start. How about {summary}?"
    public static let commitmentAdjusted = ["{summary}. That works.", "You know yourself best. {summary} it is."]
    public static let goalSaved = "Goal set. Let's get to it!"
    public static let rhythmPrompt = "Let's find a rhythm that works for you."
    public static let goalCleared = "No rush. Pick whatever feels right."
    /// Said after the Apple Health request. Health never says what was granted, so neither does Milo.
    public static let healthRequested = "That setup step is done! I'll use any data you choose to share."
    public static let completed = "Let's get to it!"
    public static let participation: [ParticipationPreference: String] = [
        .independently: "Just us, then. I'm good company.",
        .withFriends: "Friends make everything easier to keep up.",
        .findCommunity: "Let's go find your people.",
    ]
}

/// Turns onboarding events into Milo's reactions. A value type with a little memory (which lines
/// it has used, who it has greeted) so repeated events don't repeat the same words.
public struct MiloInteractionEngine: Sendable, Hashable {
    private var greetedName: String?
    private var interestLine = 0
    private var spokenInterests: Set<GoalCategory> = []
    private var saidManyInterests = false
    private var commitmentLine = 0

    public init() {}

    /// The first word of a display name, tidied for use in a sentence. `nil` when there isn't one.
    public static func firstName(from displayName: String) -> String? {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        let letters = first.filter { $0.isLetter || $0 == "-" || $0 == "'" }
        guard letters.count >= 2 else { return nil }
        return String(letters.prefix(24))
    }

    /// How Milo moves when an interest is picked: he flexes for fitness, grooves to music, gets
    /// focused for code and curious about a book.
    public static func cue(for category: GoalCategory) -> MiloCue {
        switch category {
        case .fitness, .sports: .flexing
        case .music, .creative: .grooving
        case .programming, .technology, .education, .career, .personalProjects: .focused
        case .reading: .curious
        case .sleep, .recovery: .sleepy
        case .wellness: .relaxed
        case .finance, .habitReduction: .thinking
        case .hobby, .relationships, .other: .excited
        }
    }

    public mutating func handle(_ event: OnboardingEvent) -> MiloReaction {
        switch event {
        case let .sceneAppeared(scene):
            return MiloScript.opening(scene).first ?? MiloReaction(cue: .happy)

        case let .dialogueAdvanced(scene, line):
            let lines = MiloScript.opening(scene)
            guard lines.indices.contains(line) else { return lines.last ?? MiloReaction(cue: .happy) }
            return lines[line]

        case let .nameEntered(displayName):
            guard let name = Self.firstName(from: displayName) else {
                greetedName = nil
                return MiloReaction(cue: .listening)
            }
            // Typing more letters of the same name shouldn't greet again.
            guard name != greetedName else { return MiloReaction(cue: .happy) }
            greetedName = name
            return MiloReaction(line: Self.fill(MiloScript.greeting, ["name": name]), cue: .happy, haptic: .light, flourish: .hop)

        case .usernameChecking:
            return MiloReaction(line: MiloScript.usernameChecking, cue: .thinking)

        case let .usernameValidated(handle):
            return MiloReaction(line: Self.fill(MiloScript.usernameFree, ["handle": handle]), cue: .proud, haptic: .success)

        case let .usernameRejected(problem):
            // Curious, never disappointed: a taken name is nobody's fault.
            switch problem {
            case .taken: return MiloReaction(line: MiloScript.usernameTaken, cue: .curious, haptic: .warning)
            case .invalid: return MiloReaction(line: MiloScript.usernameInvalid, cue: .curious)
            case .unverifiable: return MiloReaction(line: MiloScript.usernameUnverifiable, cue: .concerned)
            }

        case let .interestSelected(category, total):
            // Every pick gets a gesture that fits it. Words are rarer: the first time an interest
            // with a line of its own is picked, and once when the list gets varied.
            let cue = Self.cue(for: category)
            if total >= 3, !saidManyInterests {
                saidManyInterests = true
                return MiloReaction(line: MiloScript.manyInterests, cue: .excited, haptic: .selection)
            }
            if let line = MiloScript.interestLines[category], spokenInterests.insert(category).inserted {
                return MiloReaction(line: line, cue: cue, haptic: .selection)
            }
            if total == 1 {
                return MiloReaction(line: MiloScript.firstInterest, cue: cue, haptic: .selection)
            }
            return MiloReaction(cue: cue, haptic: .selection)

        case let .interestDeselected(_, total):
            return total == 0
                ? MiloReaction(line: MiloScript.noInterests, cue: .curious, haptic: .selection)
                : MiloReaction(line: MiloScript.interestRemoved, cue: .curious, haptic: .selection)

        case let .goalSelected(title):
            return MiloReaction(
                line: Self.fill(MiloScript.goalChosen, ["title": Self.trimmedTitle(title)]),
                cue: .happy,
                haptic: .selection
            )

        case let .commitmentSuggested(summary):
            return MiloReaction(line: Self.fill(MiloScript.commitmentOffer, ["summary": summary]), cue: .encouraging)

        case let .commitmentChanged(summary):
            let template = MiloScript.commitmentAdjusted[commitmentLine % MiloScript.commitmentAdjusted.count]
            commitmentLine += 1
            return MiloReaction(line: Self.sentenceCased(Self.fill(template, ["summary": summary])), cue: .happy, haptic: .selection)

        case .goalSaved:
            return MiloReaction(line: MiloScript.goalSaved, cue: .watering, haptic: .success)

        case .goalCleared:
            return MiloReaction(line: MiloScript.goalCleared, cue: .relaxed)

        case let .cosmeticEquipped(slot, id, name):
            return Self.reaction(toWearing: slot, id: id, name: name)

        case let .participationSelected(preference):
            return MiloReaction(
                line: MiloScript.participation[preference],
                cue: preference == .independently ? .happy : .excited,
                haptic: .selection
            )

        case .continuePressed:
            return MiloReaction(cue: .excited, haptic: .light, flourish: .hop)

        case let .validationFailed(message):
            return MiloReaction(line: message, cue: .curious, haptic: .warning)

        case .onboardingCompleted:
            return MiloReaction(line: MiloScript.completed, cue: .celebrating, haptic: .success, flourish: .confetti)
        }
    }

    private static func reaction(toWearing slot: CosmeticSlot, id: String, name: String) -> MiloReaction {
        guard id != slot.defaultID || slot == .bodyColor else {
            return MiloReaction(line: "Back to basics. A classic.", cue: .relaxed, haptic: .selection)
        }
        switch (slot, id) {
        case (.accessory, "glasses"), (.accessory, "sunglasses"):
            return MiloReaction(line: "Oh! Everything looks so sharp now.", cue: .proud, haptic: .selection, flourish: .adjustGlasses)
        case (.accessory, "headphones"):
            return MiloReaction(line: "Now we've got a soundtrack.", cue: .happy, haptic: .selection, flourish: .musicNotes)
        case (.hat, _):
            return MiloReaction(line: "A hat! Do I look taller?", cue: .surprised, haptic: .selection, flourish: .hatDrop)
        case (.outfit, _):
            return MiloReaction(line: "New outfit, who's this?", cue: .excited, haptic: .selection, flourish: .spin)
        case (.bodyColor, _):
            return MiloReaction(line: "\(name) suits me, I think.", cue: .happy, haptic: .selection, flourish: .hop)
        case (.expression, _):
            return MiloReaction(line: "This is my \(name.lowercased()) face.", cue: MiloCue(rawValue: id) ?? .happy, haptic: .selection)
        default:
            return MiloReaction(line: "Ooh, I like this.", cue: .happy, haptic: .selection, flourish: .hop)
        }
    }

    // MARK: Templates

    static func fill(_ template: String, _ values: [String: String]) -> String {
        values.reduce(template) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
    }

    private static func sentenceCased(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    /// Goal titles end up mid-sentence, so trailing punctuation is dropped and length capped.
    private static func trimmedTitle(_ title: String) -> String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        return clean.count > 48 ? String(clean.prefix(47)) + "…" : clean
    }
}
