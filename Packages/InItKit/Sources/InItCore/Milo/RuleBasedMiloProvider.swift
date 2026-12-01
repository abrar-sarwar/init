import Foundation

/// Milo's offline brain: deterministic intent matching over the user's own goals and progress.
/// No network, no model, no fabricated numbers: every figure comes from `MiloContext`.
public struct RuleBasedMiloProvider: MiloModelProvider {
    public init() {}

    public func reply(to message: String, history: [MiloChatMessage], context: MiloContext) async throws -> MiloReply {
        let text = message.lowercased()
        let name = context.displayName.split(separator: " ").first.map(String.init) ?? "friend"

        if matches(text, ["are you human", "are you real", "are you a person", "are you an ai", "are you a bot"]) {
            return MiloReply(
                text: "I'm Milo, an AI companion that lives in InIt. Not a person, but I'm genuinely on your side. 🌱",
                mood: .happy
            )
        }
        if matches(text, [
            "diagnos", "depress", "anxiety", "suicid", "self harm", "medication", "eating disorder", "chest pain", "anorex", "bulimi",
        ]) {
            return MiloReply(
                text: "That sounds like a lot, \(name), and it matters. I'm not able to give medical or mental-health advice. Please reach out to a doctor, a counsellor, or someone you trust. If you're in danger right now, call your local emergency number. I'm still here for the small daily stuff whenever you want.",
                mood: .thinking
            )
        }
        if Self.isUnsafeWeightRequest(text) {
            return MiloReply(
                text: "I can't help with losing weight fast, very low calorie plans or going without food, \(name). Those can do real harm. What I can do is set up a steady plan: a target you choose, a gentle check-in once a week, no deadline. For anything faster or more specific, a doctor or dietitian is the right person.",
                mood: .thinking
            )
        }
        if matches(
            text,
            ["how many calories", "how much should i eat", "what should i eat", "calorie deficit", "how much protein", "how few"]
        ) {
            return MiloReply(
                text: "I can't tell you how much to eat. That depends on things I can't know, and it's a question for a doctor or dietitian. In Nutrition you can set a daily target yourself, and adults can ask for an estimate from a standard formula. It's labelled as an estimate, and you can change it.",
                mood: .thinking
            )
        }
        if matches(text, ["unlock", "outfit", "costume", "how close"]), text.contains("milo") || matches(text, ["outfit", "costume"]) {
            return outfitProgress(text: text, context: context)
        }
        if matches(text, ["make it easier", "start smaller", "lower the target", "less time", "make it smaller"]),
           let previous = history.reversed().compactMap(\.proposal).first {
            return smallerCommitment(from: previous)
        }
        if matches(text, ["recommend a community", "find a community", "recommend a circle", "find a circle"]) {
            guard !context.recommendedCommunities.isEmpty else {
                return MiloReply(text: "I don't have a community match right now. You can browse Explore by interest.", mood: .thinking)
            }
            let names = context.recommendedCommunities.joined(separator: ", ")
            return MiloReply(text: "Try looking for \(names) in Explore, \(name). See which one feels right to you.")
        }
        if matches(text, ["routine", "build a habit"]) {
            guard let goal = context.goals.first(where: { !$0.snapshot.isComplete })?.goal else {
                return MiloReply(text: "Pick one thing you want to work on, then give it a regular time in your day.")
            }
            return MiloReply(
                text: "Try fitting \(goal.title) after something you already do, \(name). Choose an easy cue, like finishing breakfast, and set out what you'll need the night before."
            )
        }
        if matches(text, ["plan my day", "what should i do", "today", "what's next", "whats next"]) {
            return planDay(name: name, context: context)
        }
        if matches(text, ["week", "how am i doing", "how's it going", "progress", "reflect", "recap"]) {
            return reflect(name: name, context: context)
        }
        if matches(text, ["pep talk", "motivat", "encourag", "i can't", "i cant", "give up", "tired", "behind", "missed", "failed"]) {
            return pepTalk(name: name, context: context)
        }
        if let kind = Self.healthKind(for: text) {
            return healthReply(kind, text: text, name: name, context: context)
        }
        if GroupChallengeIdeas.isRequest(text) {
            // "Suggest another" walks through the ideas without repeating the ones already shown.
            let shown = Set(history.compactMap(\.challengeProposal?.id))
            let ideas = GroupChallengeIdeas.proposals(for: text, interests: context.interests, friendCount: context.friendCount)
            let wantsAnother = matches(text, ["another", "something else", "different"])
            if let idea = (wantsAnother ? ideas.first { !shown.contains($0.id) } : nil) ?? ideas.first {
                return MiloReply(
                    text: "Here's one your group could do together, \(name). It's a draft: change anything, then you decide who to invite.",
                    challengeProposal: idea,
                    mood: .cheering
                )
            }
        }
        if let proposal = Self.proposal(for: text) {
            return MiloReply(
                text: "Love that, \(name). Here's a starting plan. It's small on purpose, because small is what sticks. Change anything you like before you say yes.",
                proposal: proposal, mood: .cheering
            )
        }
        if matches(text, ["new goal", "start a goal", "help me start", "want to", "i'd like to", "id like to", "learn", "get better at"]) {
            return MiloReply(
                text: "Tell me the thing in your own words, like \"I want to learn guitar\" or \"I want to read more\", and I'll sketch a plan you can tweak.",
                mood: .thinking
            )
        }
        if matches(text, ["hi", "hey", "hello", "yo", "sup"]) {
            return MiloReply(text: "Hey \(name)! Want me to plan your day, look at your week, or help shape a new goal?", mood: .happy)
        }
        if matches(text, ["thank", "thanks", "ty"]) {
            return MiloReply(text: "Anytime. We're in it together. 💚", mood: .happy)
        }
        return MiloReply(
            text: "I can plan your day, look back at your week, or turn something you want into a goal. Try \"I want to…\" and finish the sentence.",
            mood: .thinking
        )
    }

    // MARK: Intents

    private func smallerCommitment(from proposal: GoalProposal) -> MiloReply {
        let original = proposal.target
        let target: GoalTarget
        switch original.metric {
        case .completion:
            guard original.cadence == .daily else {
                return MiloReply(text: "Try giving the first check-in a specific time that fits your week.")
            }
            target = .completion(cadence: .weekly)
        case .duration:
            target = GoalTarget(metric: .duration, value: max(60, (original.value / 120).rounded(.down) * 60), cadence: original.cadence)
        case .count:
            target = GoalTarget(metric: original.metric, value: max(1, (original.value / 2).rounded(.down)), cadence: original.cadence)
        case .quantity:
            target = GoalTarget(metric: original.metric, value: original.value / 2, cadence: original.cadence)
        }
        guard target.cadence != original.cadence || target.value < original.value else {
            return MiloReply(text: "The target is already small. Try putting the first check-in right after something you already do.")
        }
        return MiloReply(
            text: "Let's start smaller. Try this for one commitment period, then see how it fits.",
            proposal: GoalProposal(
                title: "Small start: \(proposal.category.displayName)",
                category: proposal.category,
                target: target,
                rationale: "A gentler first step toward \(proposal.title). You can adjust it as you go.",
                milestones: []
            )
        )
    }

    private func planDay(name: String, context: MiloContext) -> MiloReply {
        let open = context.goals.filter { !$0.snapshot.isComplete }
        let done = context.goals.filter(\.snapshot.isComplete)
        guard !context.goals.isEmpty else {
            return MiloReply(
                text: "Your day is a blank page, \(name). Tell me one thing you want to get better at and I'll turn it into a first goal.",
                mood: .thinking
            )
        }
        guard !open.isEmpty else {
            return MiloReply(
                text: "Everything's done for this period: \(done.map(\.goal.title).joined(separator: ", ")). Rest counts too. 🎉",
                mood: .cheering
            )
        }
        let lines = open.prefix(3).map { "• \($0.goal.title): \(Self.remaining($0))" }.joined(separator: "\n")
        let extra = open.count > 3 ? "\n…and \(open.count - 3) more when you're ready." : ""
        return MiloReply(
            text: "Here's a gentle plan, \(name):\n\(lines)\(extra)\nStart with the smallest one. Momentum does the rest.",
            mood: .happy
        )
    }

    private func reflect(name: String, context: MiloContext) -> MiloReply {
        guard !context.goals.isEmpty else {
            return MiloReply(text: "Nothing to look back on yet, and that's fine. Want to set a first goal?", mood: .thinking)
        }
        let done = context.goals.filter(\.snapshot.isComplete).count
        let streaks = context.goals.compactMap { state -> String? in
            guard let streak = state.snapshot.currentStreak, streak >= 2 else { return nil }
            return "\(state.goal.title) (\(streak) in a row)"
        }
        var text = "\(done) of \(context.goals.count) goals are done for their current period."
        if !streaks.isEmpty {
            text += " Streaks going: \(streaks.joined(separator: ", "))."
        }
        if let closest = context.goals.filter({ !$0.snapshot.isComplete })
            .max(by: { $0.snapshot.completionFraction < $1.snapshot.completionFraction }), closest.snapshot.completionFraction > 0 {
            text += " Closest to done: \(closest.goal.title) at \(Int((closest.snapshot.completionFraction * 100).rounded()))%."
        }
        return MiloReply(text: text + " Proud of you for showing up, \(name).", mood: done > 0 ? .cheering : .happy)
    }

    private func pepTalk(name: String, context: MiloContext) -> MiloReply {
        let easiest = context.goals.filter { !$0.snapshot.isComplete }
            .max { $0.snapshot.completionFraction < $1.snapshot.completionFraction }
        var text = "Missing a day doesn't erase the days you showed up, \(name). Nobody's keeping score against you here."
        if let easiest {
            text += " If you want one tiny win: \(easiest.goal.title). Even five minutes counts."
        }
        return MiloReply(text: text, mood: .happy)
    }

    // MARK: Health goals and outfits

    /// Requests no plan here should serve: speed, starvation, purging. Matched before anything is proposed.
    static func isUnsafeWeightRequest(_ text: String) -> Bool {
        let aboutWeight = ["weight", "calorie", "diet", "fat", "eat", "kg", "kilo", "pound", "lbs", "bulk"].contains { text.contains($0) }
        guard aboutWeight else { return false }
        return [
            "starv", "purg", "crash diet", "as fast as", "fast as possible", "quickly as possible", "weight fast", "fat fast", "rapid",
            "stop eating", "skip meals", "skipping meals", "not eating", "without eating", "laxative", "diet pill", "fewest calories",
            "500 calories", "600 calories", "800 calories", "1000 calories", "in a week", "in one week", "in two weeks", "in 2 weeks",
            "in 10 days", "in a month", "by next week", "dirty bulk",
        ].contains { text.contains($0) }
    }

    /// The health goal a sentence is asking for, if any. Weight first, so "lose weight and get fit"
    /// is a weight plan rather than a gym one.
    static func healthKind(for text: String) -> HealthGoalKind? {
        let intents: [(keys: [String], kind: HealthGoalKind)] = [
            (["lose weight", "weight loss", "lose some weight", "slim down", "lose fat", "drop weight", "lose a few"], .loseWeight),
            (["gain weight", "put on weight", "bulk up", "weight gain", "gain some weight"], .gainWeight),
            (["maintain my weight", "maintain weight", "keep my weight", "hold my weight", "stay at my weight"], .maintainWeight),
            (["muscle"], .buildMuscle),
            (["stronger", "strength"], .improveStrength),
            (["endurance", "stamina", "cardio"], .improveEndurance),
            (["steps", "walk more", "walking more"], .increaseSteps),
            ([
                "protein", "calorie", "macro", "nutrition", "what i eat", "eat better", "eat health", "eating better", "eating health",
                "my diet", "track my food", "track food", "track meals", "track my meals",
            ], .improveNutrition),
            (["hydrat", "drink more water", "more water", "drink water"], .stayHydrated),
            (["sleep", "bedtime"], .improveSleep),
            (["gym", "workout", "work out", "exercise", "get fit", "in shape"], .exerciseConsistently),
        ]
        let asking = ["want", "i'd like", "id like", "help me", "start", "goal", "track", "need to", "trying to", "get better", "more"]
            .contains { text.contains($0) }
        guard asking else { return nil }
        return intents.first { intent in intent.keys.contains { text.contains($0) } }?.kind
    }

    /// A health goal as a proposal. Approving it opens that goal's own setup, so nothing is created
    /// until the person has filled in and confirmed the details there.
    public static func proposal(for kind: HealthGoalKind) -> GoalProposal {
        let commitment = kind.commitment
        let target = commitment.target(for: commitment.suggested)
        let amount = commitment.suggested.formatted(.number.grouping(.automatic).precision(.fractionLength(0)))
        let title = switch kind {
        case .loseWeight, .gainWeight, .maintainWeight: kind.title
        case .buildMuscle: "Strength train \(amount) times a week"
        case .improveStrength: "Lift \(amount) times a week"
        case .exerciseConsistently: "Move \(amount) times a week"
        case .improveEndurance: "Cardio \(amount) times a week"
        case .increaseSteps: "Walk \(amount) steps a day"
        case .improveSleep: "Sleep \((commitment.suggested / 60).formatted(.number.precision(.fractionLength(0 ... 1)))) hours a night"
        case .improveNutrition: "Log what I eat"
        case .stayHydrated: "Drink \(amount) glasses of water a day"
        }
        var notes = [kind.trackingNote]
        if kind.offersNutritionTracking {
            notes.append("Meal logging is optional, with or without calories, and stays private.")
        }
        let goal = Goal(ownerID: UserID(), title: title, category: kind.category, target: target, healthKind: kind)
        if let track = CostumeTrackCatalog.standard.track(for: goal) {
            notes.append("Counts toward \(track.name): \(ConsistencyEngine.requiredDays) days of consistency earns the outfit.")
        }
        return GoalProposal(
            title: title, category: kind.category, target: target, rationale: kind.rationale, milestones: [], healthKind: kind,
            notes: notes
        )
    }

    private func healthReply(_ kind: HealthGoalKind, text: String, name: String, context: MiloContext) -> MiloReply {
        var lead: String
        switch kind {
        case .loseWeight, .gainWeight, .maintainWeight:
            lead = "I can help with that, \(name). Here's a steady plan: you choose the target, check in once a week, and there's no deadline. I'll ask a few things when you set it up, and you can skip most of them."
        case .improveNutrition where ["protein", "calorie", "macro"].contains(where: { text.contains($0) }):
            lead = "You can track that in Nutrition: you set the daily amount yourself and log it with your meals. It's optional and private, and I never fill in numbers for you."
            if let logged = context.nutrition?.proteinToday, text.contains("protein") {
                let amount = logged.formatted(.number.precision(.fractionLength(0)))
                lead += context.nutrition?.proteinTarget.map {
                    " So far today you've logged \(amount) g of \($0.formatted(.number.precision(.fractionLength(0)))) g of protein."
                } ?? " So far today you've logged \(amount) g of protein."
            }
            lead += " If you'd like a goal to go with it, here's a small one."
        default:
            lead = "Love that, \(name). Here's a starting plan. It's small on purpose, because small is what sticks. You can change anything when you set it up."
        }
        return MiloReply(text: lead, proposal: Self.proposal(for: kind), mood: .cheering)
    }

    /// "How close am I to unlocking Gym Milo?", answered from the ledger and nothing else.
    private func outfitProgress(text: String, context: MiloContext) -> MiloReply {
        let rule = "Days don't need to be in a row, and rest days your plan leaves free count when you keep the plan."
        func line(_ outfit: MiloContext.OutfitState) -> String {
            let left = max(0, outfit.required - outfit.days)
            return "\(outfit.name): \(outfit.days) of \(outfit.required) consistency days, \(left) more to unlock."
        }
        let named = context.outfits.first { outfit in
            let name = outfit.name.lowercased()
            return text.contains(name) || text.contains(name.replacingOccurrences(of: " milo", with: "") + " ")
        }
        if let named {
            if named.isUnlocked {
                return MiloReply(
                    text: "\(named.name) is already yours. It's in the wardrobe whenever you want to wear it.",
                    mood: .cheering
                )
            }
            if named.days == 0, !named.hasActiveGoal {
                return MiloReply(
                    text: "You haven't started on \(named.name) yet. It's earned with \(named.required) days of consistency on a goal for \(named.area). Making the goal doesn't unlock it; keeping it does."
                )
            }
            return MiloReply(text: "\(line(named)) \(rule)")
        }
        let underway = context.outfits.filter { !$0.isUnlocked && ($0.days > 0 || $0.hasActiveGoal) }.sorted { $0.days > $1.days }
        guard !underway.isEmpty else {
            return MiloReply(
                text: "Outfits are earned, never bought: \(ConsistencyEngine.requiredDays) days of consistency on a goal unlocks the one that goes with it. Start a goal and I'll keep count."
            )
        }
        return MiloReply(text: underway.prefix(3).map(line).joined(separator: "\n") + "\n" + rule)
    }

    // MARK: Helpers

    private func matches(_ text: String, _ needles: [String]) -> Bool {
        needles.contains { needle in
            needle.count <= 3 ? text.split(whereSeparator: { !$0.isLetter }).contains { $0 == needle } : text.contains(needle)
        }
    }

    static func remaining(_ state: MiloContext.GoalState) -> String {
        let left = max(0, state.snapshot.targetValue - state.snapshot.accumulatedValue)
        switch state.goal.target.metric {
        case .completion: return "not done yet"
        case .duration: return "\(Int((left / 60).rounded(.up))) min to go"
        case let .count(unit), let .quantity(unit): return "\(left.formatted(.number.precision(.fractionLength(0 ... 1)))) \(unit) to go"
        }
    }

    /// Turns an ambition in plain words into a concrete, editable proposal. Deterministic templates.
    public static func proposal(for text: String) -> GoalProposal? {
        struct Template { let keys: [String]
            let make: () -> GoalProposal
        }
        let templates: [Template] = [
            Template(keys: ["guitar", "piano", "drum", "sing", "violin", "instrument", "music"]) {
                GoalProposal(
                    title: "Practice 20 minutes a day",
                    category: .music,
                    target: GoalTarget(metric: .duration, value: 20 * 60, cadence: .daily),
                    rationale: "Short daily practice beats one long weekend session.",
                    milestones: ["First full week", "Play one song start to finish", "30 days of practice"]
                )
            },
            Template(keys: ["run", "jog", "5k", "marathon"]) {
                GoalProposal(
                    title: "Run 3 times a week",
                    category: .fitness,
                    target: GoalTarget(metric: .count(unitLabel: "runs"), value: 3, cadence: .weekly),
                    rationale: "Three easy runs build the habit without burning you out.",
                    milestones: ["First week complete", "Run 20 minutes without stopping", "One month of consistency"]
                )
            },
            Template(keys: ["gym", "workout", "lift", "exercise", "fit", "climb", "swim", "yoga"]) {
                GoalProposal(
                    title: "Move 3 times a week",
                    category: .fitness,
                    target: GoalTarget(metric: .count(unitLabel: "sessions"), value: 3, cadence: .weekly),
                    rationale: "Showing up matters more than how hard the session is.",
                    milestones: ["First week complete", "Four weeks in a row", "Try one new activity"]
                )
            },
            Template(keys: ["read", "book", "novel"]) {
                GoalProposal(
                    title: "Read 20 pages a day",
                    category: .reading,
                    target: GoalTarget(metric: .quantity(unitLabel: "pages"), value: 20, cadence: .daily),
                    rationale: "Twenty pages a day is roughly a book every two weeks.",
                    milestones: ["Finish your first book", "Seven-day streak", "Three books done"]
                )
            },
            Template(keys: ["code", "coding", "program", "app", "python", "swift", "javascript", "leetcode"]) {
                GoalProposal(
                    title: "Code for 30 minutes a day",
                    category: .programming,
                    target: GoalTarget(metric: .duration, value: 30 * 60, cadence: .daily),
                    rationale: "Daily contact with the code keeps the context in your head.",
                    milestones: ["Ship something tiny", "Two-week streak", "Share a project with a friend"]
                )
            },
            Template(keys: ["study", "exam", "class", "homework", "language", "spanish", "korean", "french", "japanese", "math"]) {
                GoalProposal(
                    title: "Study 45 minutes a day",
                    category: .education,
                    target: GoalTarget(metric: .duration, value: 45 * 60, cadence: .daily),
                    rationale: "One focused block a day adds up to over five hours a week.",
                    milestones: ["Five focused days", "Finish one unit", "A month of steady study"]
                )
            },
            Template(keys: ["save", "saving", "money", "budget", "debt"]) {
                GoalProposal(
                    title: "Save 50 dollars a week",
                    category: .finance,
                    target: GoalTarget(metric: .quantity(unitLabel: "dollars"), value: 50, cadence: .weekly),
                    rationale: "A small weekly amount you can actually keep. This one stays private by default.",
                    milestones: ["First deposit", "Four weeks in a row", "First 500 saved"]
                )
            },
            Template(keys: ["sleep", "bed", "wake up"]) {
                GoalProposal(
                    title: "In bed by 11pm",
                    category: .sleep,
                    target: .completion(cadence: .daily),
                    rationale: "A steady bedtime does more than a perfect one.",
                    milestones: [
                        "Three nights in a row",
                        "A full week",
                        "Two weeks steady"
                    ]
                )
            },
            Template(keys: ["meditat", "mindful", "journal", "breath"]) {
                GoalProposal(
                    title: "10 mindful minutes a day",
                    category: .wellness,
                    target: GoalTarget(metric: .duration, value: 10 * 60, cadence: .daily),
                    rationale: "Ten minutes is short enough to never skip.",
                    milestones: ["Five days", "Two weeks", "Thirty days"]
                )
            },
            Template(keys: ["draw", "sketch", "paint", "write", "art", "design", "photo"]) {
                GoalProposal(
                    title: "Create something every day",
                    category: .creative,
                    target: .completion(cadence: .daily),
                    rationale: "Quantity first. Quality sneaks in on its own.",
                    milestones: [
                        "Seven pieces",
                        "Share one with a circle",
                        "Thirty pieces"
                    ]
                )
            },
        ]
        let wantsGoal = ["want to", "i'd like", "id like", "learn", "start", "get better", "goal", "help me", "more", "practice"]
            .contains { text.contains($0) }
        guard wantsGoal else { return nil }
        return templates.first { template in template.keys.contains { text.contains($0) } }?.make()
    }
}
