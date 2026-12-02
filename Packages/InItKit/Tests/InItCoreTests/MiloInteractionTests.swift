import Foundation
import InItCore
import Testing

@Suite("Milo's onboarding interaction engine")
struct MiloInteractionTests {
    @Test("Every scene opens with a line, and Milo introduces himself in the approved words")
    func openings() {
        for scene in OnboardingScene.allCases {
            let lines = MiloScript.opening(scene)
            #expect(!lines.isEmpty, "\(scene) has nothing to say")
            let allHaveText = lines.allSatisfy { !($0.line ?? "").isEmpty }
            #expect(allHaveText)
        }
        #expect(MiloScript.opening(.meetMilo).map(\.line) == [
            "Hey! I'm Milo.",
            "I'm here to help you grow, one little step at a time.",
        ])
        #expect(MiloScript.opening(.meetMilo).first?.cue == .waving)
        #expect(MiloScript.opening(.name).first?.line == "What should I call you?")
        #expect(MiloScript.opening(.interests).first?.line == "What should we grow?")
        #expect(MiloScript.opening(.firstGoal).first?.line == "What would you like to start growing?")
        #expect(MiloScript.opening(.appleHealth).first?.line == "I can keep count while you get on with it.")
        #expect(MiloScript.opening(.circles).map(\.line) == [
            "Growing on your own is great...",
            "Things are better with your people.",
        ])
        #expect(MiloScript.opening(.friends).first?.line == "Know someone you'd like to grow with?")
        #expect(MiloScript.opening(.ready).map(\.line) == ["Look what we've started.", "We're in it together."])
    }

    @Test("Scenes run in order and know their neighbours")
    func sceneOrder() {
        #expect(OnboardingScene.flow == [
            .meetMilo,
            .name,
            .username,
            .interests,
            .firstGoal,
            .appleHealth,
            .circles,
            .ready
        ])
        #expect(OnboardingScene.circles.next == .ready)
        #expect(OnboardingScene.ready.previous == .circles)
        #expect(OnboardingScene.friends.index == OnboardingScene.ready.index, "the retired friends screen resumes at the ending")
        // A draft saved at the retired habit screen resumes at the ending.
        #expect(OnboardingScene.habit.index == OnboardingScene.ready.index)
        // How to grow is now chosen inside the pod scene; an old draft saved there stands with it.
        #expect(!OnboardingScene.flow.contains(.participation))
        #expect(OnboardingScene.participation.index == OnboardingScene.circles.index)
        #expect(OnboardingScene.participation.next == .ready)
        #expect(OnboardingScene.meetMilo.previous == nil)
        #expect(OnboardingScene.meetMilo.next == .name)
        #expect(OnboardingScene.ready.next == nil)
        #expect(OnboardingScene.appleHealth.previous == .firstGoal, "Apple Health follows the first commitment")
        #expect(OnboardingScene.appleHealth.next == .circles, "and leads straight to the shared pod")
        #expect(OnboardingScene.circles.index == 6)
    }

    @Test("The same event always gets the same reaction: no randomness, no network")
    func deterministic() {
        let events: [OnboardingEvent] = [
            .sceneAppeared(.meetMilo), .dialogueAdvanced(.meetMilo, line: 1), .nameEntered("Alex Rivera"),
            .usernameChecking, .usernameValidated("alex"), .interestSelected(.music, total: 1),
            .interestSelected(.reading, total: 2), .interestSelected(.fitness, total: 3), .interestSelected(.career, total: 4),
            .interestDeselected(.career, total: 3), .commitmentSuggested(summary: "15 minutes a day"),
            .commitmentChanged(summary: "20 minutes a day"), .goalSaved(title: "Learn guitar"),
            .cosmeticEquipped(slot: .hat, id: "beanie", name: "Beanie"), .participationSelected(.findCommunity),
            .continuePressed(.participation), .onboardingCompleted,
        ]
        var first = MiloInteractionEngine(), second = MiloInteractionEngine()
        let a = events.map { first.handle($0) }
        let b = events.map { second.handle($0) }
        #expect(a == b)
    }

    @Test("Milo greets by first name once, not on every keystroke")
    func greeting() {
        var engine = MiloInteractionEngine()
        #expect(engine.handle(.nameEntered("A")).line == nil, "one letter is not a name yet")
        let hello = engine.handle(.nameEntered("Alex"))
        #expect(hello.line == "Nice to meet you, Alex!")
        #expect(hello.cue == .happy)
        #expect(hello.haptic == .light)
        #expect(engine.handle(.nameEntered("Alex Rivera")).line == nil, "same first name, no second greeting")
        #expect(engine.handle(.nameEntered("Sam Rivera")).line == "Nice to meet you, Sam!")
        #expect(MiloInteractionEngine.firstName(from: "  jordan  lee ") == "jordan")
        #expect(MiloInteractionEngine.firstName(from: "") == nil)
        #expect(MiloInteractionEngine.firstName(from: "42") == nil)
    }

    @Test("Milo only says a username is free after validation succeeded")
    func usernames() {
        var engine = MiloInteractionEngine()
        let checking = engine.handle(.usernameChecking)
        #expect(checking.cue == .thinking)
        #expect(checking.line?.contains("yours") == false)
        let free = engine.handle(.usernameValidated("alex"))
        #expect(free.line == "@alex is all yours.")
        #expect(free.haptic == .success)
        let taken = engine.handle(.usernameRejected(.taken))
        #expect(taken.line?.contains("yours") == false)
        #expect(taken.cue == .curious, "a taken name is nobody's fault")
        let unknown = engine.handle(.usernameRejected(.unverifiable))
        #expect(unknown.line?.contains("yours") == false)
        #expect(unknown.line?.contains("couldn't check") == true)
        #expect(engine.handle(.usernameRejected(.invalid)).line?.contains("3 to 20") == true)
    }

    @Test("Every pick gets a fitting gesture; Milo speaks only now and then, and never says the same thing twice")
    func interests() {
        var engine = MiloInteractionEngine()
        let fitness = engine.handle(.interestSelected(.fitness, total: 1))
        #expect(fitness.line == "Getting stronger? I'm in.")
        #expect(fitness.cue == .flexing)
        let reading = engine.handle(.interestSelected(.reading, total: 2))
        #expect(reading.line == "Ooh, what are we reading?")
        #expect(reading.cue == .curious)
        // The third pick of a mixed list gets the one remark about variety.
        let third = engine.handle(.interestSelected(.hobby, total: 3))
        #expect(third.line == MiloScript.manyInterests)
        #expect(third.cue == .excited)
        // After that a pick with a line of its own still gets it, once.
        let music = engine.handle(.interestSelected(.music, total: 4))
        #expect(music.line == "Now we've got a soundtrack.")
        #expect(music.cue == .grooving)
        // Picked again later: a gesture, no words.
        _ = engine.handle(.interestDeselected(.fitness, total: 3))
        let again = engine.handle(.interestSelected(.fitness, total: 4))
        #expect(again.line == nil && again.cue == .flexing && again.haptic == .selection)
        // An interest without a line of its own is a gesture only.
        let projects = engine.handle(.interestSelected(.personalProjects, total: 5))
        #expect(projects.line == nil && projects.cue == .focused)
        // A first pick without a line of its own still gets a hello.
        var fresh = MiloInteractionEngine()
        #expect(fresh.handle(.interestSelected(.personalProjects, total: 1)).line == MiloScript.firstInterest)
        #expect(MiloInteractionEngine.cue(for: .programming) == .focused)
        #expect(engine.handle(.interestDeselected(.music, total: 3)).cue == .curious)
        #expect(engine.handle(.interestDeselected(.reading, total: 0)).line == MiloScript.noInterests)
    }

    @Test("The first commitment is offered small, and changes are accepted without argument")
    func commitment() {
        var engine = MiloInteractionEngine()
        let offer = engine.handle(.commitmentSuggested(summary: "15 minutes a day"))
        #expect(offer.line == "Let's make it easy to start. How about 15 minutes a day?")
        #expect(offer.cue == .encouraging)
        let changed = engine.handle(.commitmentChanged(summary: "30 minutes a day"))
        #expect(changed.line == "30 minutes a day. That works.")
        let again = engine.handle(.commitmentChanged(summary: "10 minutes a day"))
        #expect(again.line == "You know yourself best. 10 minutes a day it is.")
        // Saving the goal: Milo waters the plant it grows on.
        let saved = engine.handle(.goalSaved(title: "Learn guitar"))
        #expect(saved.cue == .watering)
        #expect(saved.line == "Goal set. Let's get to it!")
    }

    @Test("Wearing something makes Milo react in a way that fits the piece")
    func cosmetics() {
        var engine = MiloInteractionEngine()
        #expect(engine.handle(.cosmeticEquipped(slot: .accessory, id: "glasses", name: "Glasses")).flourish == .adjustGlasses)
        #expect(engine.handle(.cosmeticEquipped(slot: .accessory, id: "headphones", name: "Headphones")).flourish == .musicNotes)
        #expect(engine.handle(.cosmeticEquipped(slot: .hat, id: "beanie", name: "Beanie")).flourish == .hatDrop)
        #expect(engine.handle(.cosmeticEquipped(slot: .outfit, id: "gym", name: "Gym Milo")).flourish == .spin)
        #expect(engine.handle(.cosmeticEquipped(slot: .bodyColor, id: "peach", name: "Peach")).line == "Peach suits me, I think.")
        let off = engine.handle(.cosmeticEquipped(slot: .hat, id: "none", name: "No hat"))
        #expect(off.flourish == nil)
        #expect(off.cue == .relaxed)
    }

    @Test("Pressing continue makes Milo react without changing what he said")
    func continuePressed() {
        var engine = MiloInteractionEngine()
        let reaction = engine.handle(.continuePressed(.meetMilo))
        #expect(reaction.line == nil)
        #expect(reaction.cue == .excited)
        #expect(reaction.haptic == .light)
        #expect(reaction.flourish == .hop)
    }

    @Test("Problems are met with curiosity or care, never blame")
    func neverShaming() {
        var engine = MiloInteractionEngine()
        let failed = engine.handle(.validationFailed("Pick at least one so I know where to start."))
        #expect(failed.cue == .curious)
        #expect(failed.haptic == .warning)
        var lines: [String] = OnboardingScene.allCases.flatMap { MiloScript.opening($0).compactMap(\.line) }
        lines += [
            MiloScript.usernameTaken, MiloScript.usernameInvalid, MiloScript.usernameUnverifiable, MiloScript.noInterests,
            MiloScript.interestRemoved, MiloScript.goalCleared,
        ]
        lines += MiloScript.participation.values
        let banned = ["should have", "you failed", "lazy", "disappointed", "shame", "guilt", "wrong with you", "try harder"]
        for line in lines {
            for phrase in banned {
                #expect(!line.lowercased().contains(phrase), "\"\(line)\" must not shame")
            }
        }
        #expect(!MiloCue.allCases.map(\.rawValue).contains("angry"))
    }

    @Test("Each way of growing gets its own answer, and finishing celebrates")
    func participationAndFinish() {
        var engine = MiloInteractionEngine()
        let lines = Set(ParticipationPreference.allCases.compactMap { engine.handle(.participationSelected($0)).line })
        #expect(lines.count == ParticipationPreference.allCases.count)
        let done = engine.handle(.onboardingCompleted)
        #expect(done.cue == .celebrating)
        #expect(done.flourish == .confetti)
        #expect(done.haptic == .success)
    }
}
