import Foundation
import InItCore
import InItDesignSystem
import InItFeatures
import InItFixtures
import InItPersistence
import Testing

@Suite("Onboarding with Milo")
@MainActor
struct OnboardingTests {
    private struct Harness {
        let dependencies: AppDependencies
        let session: SessionController
        let userID: UserID
        let drafts: InMemoryOnboardingDraftStore
    }

    /// A signed-in account with no profile yet: exactly where onboarding starts.
    private func harness(
        profiles: [UserProfile] = [],
        profileRepository: (any ProfileRepository)? = nil,
        goals: (any GoalRepository)? = nil,
        drafts: InMemoryOnboardingDraftStore = InMemoryOnboardingDraftStore()
    ) async -> Harness {
        let userID = UserID()
        var deps = AppDependencies.preview
        deps.currentUserID = userID
        deps.auth = FixedSessionAuthRepository(session: AuthSession(userID: userID, email: "alex.rivera@example.com", expiresAt: nil))
        deps.profiles = profileRepository ?? InMemoryProfileRepository(profiles: profiles)
        deps.goals = goals ?? InMemoryGoalRepository()
        deps.onboardingDrafts = drafts
        let session = SessionController(dependencies: deps)
        await session.refresh()
        return Harness(dependencies: deps, session: session, userID: userID, drafts: drafts)
    }

    private func model(_ h: Harness) async -> OnboardingViewModel {
        let viewModel = OnboardingViewModel(dependencies: h.dependencies, session: h.session, reduceMotion: true)
        await viewModel.start()
        return viewModel
    }

    /// Fills in a name and a username that passes the real availability check.
    private func identify(_ viewModel: OnboardingViewModel, name: String = "Alex Rivera", handle: String = "alex.r") async {
        viewModel.displayName = name
        viewModel.handle = handle
        await viewModel.checkHandle()
    }

    @Test("A new account starts with Milo's introduction, in his own words")
    func startsWithMilo() async {
        let h = await harness()
        #expect(h.session.phase.session != nil, "signed in, not yet onboarded")
        let viewModel = await model(h)
        #expect(viewModel.scene == .meetMilo)
        #expect(viewModel.line == "Hey! I'm Milo.")
        #expect(viewModel.animator.state == .waving)
        #expect(viewModel.canContinue, "the introduction can always be skipped past")
        #expect(viewModel.continueTitle == "Let's grow")
        #expect(viewModel.advanceDialogue())
        #expect(viewModel.line == "I'm here to help you grow, one little step at a time.")
        #expect(!viewModel.advanceDialogue(), "nothing more to say")
    }

    @Test("The whole flow, scene by scene, ends with a real profile, a real goal and a saved look")
    func completeFlow() async throws {
        let h = await harness()
        let viewModel = await model(h)

        await viewModel.advance()
        #expect(viewModel.scene == .name)
        #expect(viewModel.line == "What should I call you?")
        #expect(viewModel.handle == "alex.rivera", "username suggested from the sign-up email")
        #expect(!viewModel.canContinue, "a name is needed, and the username hasn't been checked yet")

        await identify(viewModel)
        #expect(viewModel.handleStatus == .available)
        #expect(viewModel.line == "@alex.r is all yours.")
        viewModel.nameSettled()
        #expect(viewModel.line == "Nice to meet you, Alex!")
        await viewModel.advance()

        #expect(viewModel.scene == .interests)
        #expect(!viewModel.canContinue)
        viewModel.toggleInterest(.music)
        #expect(viewModel.line == "That's a good one!")
        viewModel.toggleInterest(.reading)
        #expect(viewModel.interests == [.music, .reading])
        await viewModel.advance()

        #expect(viewModel.scene == .firstGoal)
        let guitar = try #require(viewModel.suggestions.first { $0.id == "guitar" }, "music was picked, so guitar is offered")
        viewModel.choose(guitar)
        #expect(viewModel.line == "Let's make it easy to start. How about 15 minutes a day?")
        #expect(viewModel.continueTitle == "Sounds good")
        viewModel.stepCommitment(1)
        #expect(viewModel.commitmentSummary == "20 minutes a day")
        #expect(try await h.dependencies.goals.goals(ownedBy: h.userID).isEmpty, "nothing is created until the person says yes")
        await viewModel.advance()
        #expect(viewModel.scene == .firstGoal, "accepting the commitment stays on the scene to show the saved goal")
        let goal = try #require(viewModel.goal)
        #expect(try await h.dependencies.goals.goals(ownedBy: h.userID).map(\.id) == [goal.id], "the goal is in the real repository")
        #expect(goal.target == GoalTarget(metric: .duration, value: 20 * 60, cadence: .daily))
        #expect(goal.visibility == .private)
        await viewModel.advance()

        #expect(viewModel.scene == .personalize)
        let glasses = try #require(viewModel.starterItems(in: .accessory).first { $0.id == "glasses" })
        viewModel.wear(glasses)
        #expect(viewModel.appearance.accessoryID == "glasses")
        #expect(viewModel.flourish?.value == .adjustGlasses)
        let peach = try #require(viewModel.starterItems(in: .bodyColor).first { $0.id == "peach" })
        viewModel.wear(peach)
        #expect(viewModel.style == MiloStyle(colorID: "peach", accessoryID: "glasses"), "the preview is the look being built")
        await viewModel.advance()

        #expect(viewModel.scene == .circles)
        #expect(viewModel.line == "Growing on your own is great...")
        viewModel.finishDialogue()
        #expect(viewModel.line == "...but it's even better when we grow together.")
        await viewModel.advance()

        #expect(viewModel.scene == .participation)
        #expect(!viewModel.canContinue)
        viewModel.choose(.findCommunity)
        await viewModel.advance()

        #expect(viewModel.scene == .ready)
        #expect(viewModel.line == "Every big thing starts somewhere.")
        #expect(viewModel.continueTitle == "Let's get InIt")
        await viewModel.advance()

        guard case .ready = h.session.phase else {
            Issue.record("onboarding should hand over to the app, got \(h.session.phase)")
            return
        }
        let profile = try await h.dependencies.profiles.profile(for: h.userID)
        #expect(profile.hasCompletedOnboarding)
        #expect(profile.displayName == "Alex Rivera")
        #expect(profile.handle == "alex.r")
        #expect(profile.interests == [.music, .reading])
        #expect(profile.participation == .findCommunity)
        #expect(profile.miloAppearance == MiloAppearance(colorID: "peach", accessoryID: "glasses"), "the look is saved on the profile")
        #expect(h.session.landingTab == .explore, "finding people starts in Explore")
        #expect(await h.drafts.draft(for: h.userID) == nil, "the draft is cleared once onboarding is done")
    }

    @Test("A username is never accepted without a successful availability check")
    func usernameValidation() async {
        let taken = UserProfile(handle: "alex", displayName: "Someone Else", onboardingCompletedAt: Date())
        let h = await harness(profiles: [taken])
        let viewModel = await model(h)
        await viewModel.advance()

        await identify(viewModel, handle: "alex")
        #expect(viewModel.handleStatus == .taken)
        #expect(!viewModel.canContinue)
        #expect(viewModel.line == MiloScript.usernameTaken)
        await viewModel.advance()
        #expect(viewModel.scene == .name, "continuing is refused while the username is taken")

        await identify(viewModel, handle: "a")
        #expect(viewModel.handleStatus == .invalid)
        #expect(!viewModel.canContinue)

        viewModel.handle = "Alex Is Here!"
        viewModel.sanitizeHandle()
        #expect(viewModel.handle == "alexishere", "only letters, digits, dot and underscore survive")

        await identify(viewModel, handle: "alex.two")
        #expect(viewModel.handleStatus == .available)
        #expect(viewModel.canContinue)
    }

    @Test("If availability can't be checked, the username is not treated as available")
    func unverifiableUsername() async {
        let h = await harness(profileRepository: UnreachableProfiles())
        let viewModel = await model(h)
        await viewModel.advance()
        await identify(viewModel, handle: "alex")
        #expect(viewModel.handleStatus == .unverifiable)
        #expect(!viewModel.canContinue)
        #expect(viewModel.line == MiloScript.usernameUnverifiable)
        #expect(viewModel.line.contains("yours") == false)
    }

    @Test("Progress survives an interruption: answers, the saved goal and the look all come back")
    func resumes() async throws {
        let h = await harness()
        let first = await model(h)
        await first.advance()
        await identify(first)
        await first.advance()
        first.toggleInterest(.fitness)
        await first.advance()
        let gym = try #require(first.suggestions.first { $0.id == "gym" })
        first.choose(gym)
        await first.advance()
        await first.advance()
        let beanie = try #require(first.starterItems(in: .hat).first { $0.id == "beanie" })
        first.wear(beanie)
        await first.advance()
        #expect(first.scene == .circles)

        // The app is closed and reopened: a fresh view model over the same stores.
        let second = await model(h)
        #expect(second.scene == .circles, "back where they stopped")
        #expect(second.displayName == "Alex Rivera")
        #expect(second.handle == "alex.r")
        #expect(second.interests == [.fitness])
        #expect(second.goal?.id == first.goal?.id, "the goal made earlier is shown, not recreated")
        #expect(second.appearance.hatID == "beanie")
        #expect(try await h.dependencies.goals.goals(ownedBy: h.userID).count == 1)
    }

    @Test("Someone who has finished onboarding is never sent through it again")
    func returningUser() async {
        let userID = UserID()
        var deps = AppDependencies.preview
        deps.currentUserID = userID
        deps.auth = FixedSessionAuthRepository(session: AuthSession(userID: userID, email: "back@example.com", expiresAt: nil))
        deps.profiles = InMemoryProfileRepository(profiles: [
            UserProfile(id: userID, handle: "back", displayName: "Back Again", onboardingCompletedAt: Date()),
        ])
        let session = SessionController(dependencies: deps)
        await session.refresh()
        guard case .ready = session.phase else {
            Issue.record("a returning user goes straight to the app, got \(session.phase)")
            return
        }
        #expect(session.landingTab == nil, "only a fresh onboarding chooses where to land")
    }

    @Test("Changing your mind about the first goal edits it instead of leaving a stray one")
    func changingTheGoal() async throws {
        let h = await harness()
        let viewModel = await model(h)
        await viewModel.advance()
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(.reading)
        await viewModel.advance()
        try viewModel.choose(#require(viewModel.suggestions.first { $0.id == "read" }))
        await viewModel.confirmGoal()
        let original = try #require(viewModel.goal)

        // "Change it" has to reopen the choices: the saved card alone gives no way to pick again.
        #expect(!viewModel.isChangingGoal)
        viewModel.changeGoal()
        #expect(viewModel.isChangingGoal && viewModel.suggestion == nil, "the picker is open again")
        #expect(viewModel.goal?.id == original.id, "the saved goal stays until a replacement is confirmed")
        // Deciding to keep it after all puts things back exactly as they were.
        viewModel.keepGoal()
        #expect(!viewModel.isChangingGoal && viewModel.goal == original)

        viewModel.changeGoal()
        viewModel.customGoalTitle = "learn how to play guitar"
        await viewModel.proposeCustomGoal()
        #expect(viewModel.suggestion?.title == "learn how to play guitar", "their words are kept as the title")
        await viewModel.confirmGoal()
        #expect(!viewModel.isChangingGoal, "confirming the replacement closes the picker")
        let stored = try await h.dependencies.goals.goals(ownedBy: h.userID)
        #expect(stored.count == 1)
        #expect(stored.first?.id == original.id)
        #expect(stored.first?.title == "learn how to play guitar")
    }

    @Test("Skipping the first goal is allowed; a failed save is reported and nothing is lost")
    func goalIsOptionalAndFailuresAreHonest() async throws {
        let skipping = await harness()
        let skip = await model(skipping)
        await skip.advance()
        await identify(skip)
        await skip.advance()
        skip.toggleInterest(.music)
        await skip.advance()
        #expect(skip.continueTitle == "Skip for now")
        await skip.advance()
        #expect(skip.scene == .personalize)
        #expect(skip.goal == nil)

        let failing = await harness(goals: UnwritableGoals())
        let viewModel = await model(failing)
        await viewModel.advance()
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(.music)
        await viewModel.advance()
        try viewModel.choose(#require(viewModel.suggestions.first))
        await viewModel.confirmGoal()
        #expect(viewModel.goal == nil, "a goal that didn't save is not shown as saved")
        #expect(viewModel.errorMessage?.contains("Couldn't save") == true)
        #expect(viewModel.suggestion != nil, "the choice is still on screen to retry")
    }

    @Test("The starter wardrobe is small, free, and wearing a piece takes off whatever clashes")
    func starterWardrobe() async throws {
        let h = await harness()
        let viewModel = await model(h)
        for slot in OnboardingViewModel.starterSlots {
            let items = viewModel.starterItems(in: slot)
            #expect(!items.isEmpty, "\(slot) has nothing to pick")
            #expect(items.count <= 8, "onboarding shows a starter set, not the whole wardrobe")
            let allFree = items.allSatisfy { $0.unlock == .free }
            #expect(allFree, "nothing earned or seasonal is offered before the person has started")
        }
        let beanie = try #require(viewModel.starterItems(in: .hat).first { $0.id == "beanie" })
        let scholar = try #require(viewModel.starterItems(in: .outfit).first { $0.id == "scholar" })
        viewModel.wear(beanie)
        #expect(viewModel.appearance.hatID == "beanie")
        viewModel.wear(scholar)
        #expect(viewModel.appearance.outfitID == "scholar")
        #expect(viewModel.appearance.hatID == "none", "the scholar's cap replaces the beanie")
        viewModel.wear(scholar)
        #expect(viewModel.appearance.outfitID == "classic", "tapping what's on takes it off")
        viewModel.resetLook()
        #expect(viewModel.appearance == .default)
    }

    @Test("Each way of growing opens the app somewhere useful")
    func landing() async {
        for (preference, tab) in [
            (ParticipationPreference.independently, AppTab.today),
            (.withFriends, .circles),
            (.findCommunity, .explore)
        ] {
            let h = await harness()
            let viewModel = await model(h)
            await viewModel.advance()
            await identify(viewModel, handle: "user.\(preference.rawValue.lowercased())")
            await viewModel.advance()
            viewModel.toggleInterest(.music)
            await viewModel.advance() // interests
            await viewModel.advance() // skip goal
            await viewModel.advance() // keep Milo
            await viewModel.advance() // circles
            viewModel.choose(preference)
            await viewModel.advance()
            await viewModel.advance()
            #expect(h.session.landingTab == tab, "\(preference) should open \(tab)")
        }
    }

    @Test("Going back keeps every answer")
    func goingBack() async {
        let h = await harness()
        let viewModel = await model(h)
        #expect(!viewModel.canGoBack)
        await viewModel.advance()
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(.music)
        viewModel.back()
        #expect(viewModel.scene == .name)
        #expect(viewModel.displayName == "Alex Rivera")
        #expect(viewModel.handleStatus == .available)
        await viewModel.advance()
        #expect(viewModel.interests == [.music])
    }
}

/// A goal store whose writes fail.
private struct UnwritableGoals: GoalRepository {
    func goals(ownedBy _: UserID) async throws -> [Goal] {
        []
    }

    func goal(id _: GoalID) async throws -> Goal {
        throw RepositoryError.notFound
    }

    func save(_: Goal) async throws {
        throw RepositoryError.unavailable(reason: "offline")
    }

    func entries(for _: GoalID) async throws -> [ProgressEntry] {
        []
    }

    func record(_: ProgressEntry) async throws {
        throw RepositoryError.unavailable(reason: "offline")
    }
}

/// A profile store that can't be reached, as when the device is offline.
private actor UnreachableProfiles: ProfileRepository {
    func profile(for _: UserID) async throws -> UserProfile {
        throw RepositoryError.unavailable(reason: "offline")
    }

    func update(_: UserProfile) async throws {
        throw RepositoryError.unavailable(reason: "offline")
    }

    func isHandleAvailable(_: String, excluding _: UserID?) async throws -> Bool {
        throw RepositoryError.unavailable(reason: "offline")
    }

    func profiles(for _: [UserID]) async throws -> [UserProfile] {
        []
    }
}
