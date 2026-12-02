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
        drafts: InMemoryOnboardingDraftStore = InMemoryOnboardingDraftStore(),
        health: (any AppleHealthAuthorizing)? = nil
    ) async -> Harness {
        let userID = UserID()
        var deps = AppDependencies.preview
        deps.currentUserID = userID
        deps.auth = FixedSessionAuthRepository(session: AuthSession(userID: userID, email: "alex.rivera@example.com", expiresAt: nil))
        deps.profiles = profileRepository ?? InMemoryProfileRepository(profiles: profiles)
        deps.goals = goals ?? InMemoryGoalRepository()
        deps.onboardingDrafts = drafts
        if let health {
            deps.tracking.providers = [health]
        }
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
        // The name and the username are separate screens: step from one to the other.
        if viewModel.scene == .name {
            await viewModel.advance()
        }
        viewModel.handle = handle
        await viewModel.checkHandle()
    }

    /// Walks a fresh account from the start to the Apple Health step, picking `category` and a first goal in it.
    private func reachAppleHealth(
        _ viewModel: OnboardingViewModel,
        category: GoalCategory,
        customGoal: String? = nil
    ) async throws {
        if viewModel.scene == .meetMilo {
            await viewModel.advance()
        }
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(category)
        await viewModel.advance()
        #expect(viewModel.scene == .firstGoal)
        if let customGoal {
            viewModel.customGoalTitle = customGoal
            await viewModel.proposeCustomGoal()
        } else {
            try viewModel.choose(#require(viewModel.suggestions.first { $0.category == category }))
        }
        #expect(viewModel.isChoosingCommitment, "the commitment is being configured")
        await viewModel.advance() // "Sounds good": adds it and returns to the list
        #expect(viewModel.goals.count == 1)
        await viewModel.advance() // Continue
    }

    @Test("The words someone types and the target they are given agree: 'Walk 8000 steps a day' is tracked as 8,000 steps")
    func typedAmountBecomesTheTarget() async throws {
        let h = await harness()
        let viewModel = await model(h)
        await viewModel.advance()
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(.fitness)
        await viewModel.advance()
        viewModel.customGoalTitle = "Walk 8000 steps a day"
        await viewModel.proposeCustomGoal()
        #expect(viewModel.suggestion?.title == "Walk 8000 steps a day")
        await viewModel.confirmGoal()
        let stored = try await h.dependencies.goals.goals(ownedBy: h.userID)
        let goal = try #require(stored.first)
        #expect(goal.title == "Walk 8000 steps a day")
        #expect(goal.target.value == 8000, "the target is the amount in the title, not Milo's own 6,000")
        #expect(goal.target.cadence == .daily)

        // An amount the plan cannot honour keeps Milo's own wording, which states what is tracked.
        viewModel.changeGoal()
        viewModel.customGoalTitle = "Run 5 km"
        await viewModel.proposeCustomGoal()
        let suggestion = try #require(viewModel.suggestion)
        #expect(suggestion.title != "Run 5 km" && suggestion.title.contains("\(Int(suggestion.suggested))"))
    }

    @Test("A leaf keeps its place while other interests come and go; a freed place is reused")
    func leavesKeepTheirPlace() async throws {
        let h = await harness()
        let viewModel = await model(h)
        viewModel.toggleInterest(.fitness)
        viewModel.toggleInterest(.reading)
        viewModel.toggleInterest(.music)
        let reading = try #require(viewModel.leafSlots[.reading])
        let music = try #require(viewModel.leafSlots[.music])
        #expect(Set(viewModel.leafSlots.values) == [0, 1, 2])

        viewModel.toggleInterest(.fitness) // takes slot 0 away, and only that one
        #expect(viewModel.leafSlots[.reading] == reading)
        #expect(viewModel.leafSlots[.music] == music)
        #expect(viewModel.leafSlots[.fitness] == nil)

        viewModel.toggleInterest(.sleep) // the freed slot is reused, with no duplicate
        #expect(viewModel.leafSlots[.sleep] == 0)
        #expect(Set(viewModel.leafSlots.values).count == viewModel.interests.count)

        viewModel.toggleInterest(.music)
        viewModel.toggleInterest(.music) // deselect and reselect never duplicates
        #expect(Set(viewModel.leafSlots.values).count == viewModel.interests.count)
    }

    @Test("Only the readings the chosen commitments use are requested, and nothing for manual ones")
    func healthRequestIsScoped() async throws {
        func run(_ ids: [String], sleep: Bool = false) async throws -> (requested: [[TrackingSourceID]], model: OnboardingViewModel) {
            let health = ScriptedAppleHealthProvider()
            let h = await harness(health: health)
            let viewModel = await model(h)
            await viewModel.advance()
            await identify(viewModel)
            await viewModel.advance()
            viewModel.toggleInterest(.fitness)
            viewModel.toggleInterest(.reading)
            await viewModel.advance()
            for id in ids {
                try viewModel.choose(#require(GoalSuggestionCatalog.all.first { $0.id == id }))
                await viewModel.confirmGoal()
            }
            await viewModel.advance()
            await viewModel.refreshHealthStatus()
            viewModel.useHealthForGoal = true
            viewModel.wantsSleep = sleep
            await viewModel.connectAppleHealth()
            return await (health.requestedSources, viewModel)
        }
        // Several tracked commitments: exactly their readings, once each.
        let tracked = try await run(["gym", "move"])
        #expect(tracked.requested == [[.healthWorkouts, .healthWorkoutMinutes]])
        let asked = Set(tracked.requested.flatMap(\.self))
        for unrelated in [TrackingSourceID.healthSteps, .healthDistance, .healthSleep] {
            #expect(!asked.contains(unrelated), "\(unrelated) was not asked for")
        }
        // A commitment Health cannot count: nothing is requested, and onboarding moves on.
        let manual = try await run(["read"])
        #expect(manual.requested.isEmpty)
        #expect(manual.model.scene == .circles)
        #expect(manual.model.healthCategories.isEmpty)
        #expect(manual.model.answeredAppleHealth)
        // A mix: only the readings the tracked one needs.
        let mixed = try await run(["read", "gym"])
        #expect(mixed.requested == [[.healthWorkouts]])

        // The rule, pinned: what is requested is the union of the chosen commitments' Health sources
        // (TrackingRegistry.suitableSources per commitment), plus sleep only when opted in.
        for ids in [["gym"], ["gym", "move"], ["read", "gym"], ["read"]] {
            let result = try await run(ids)
            let expected = TrackingRegistry.onboardingHealthRequest(
                commitmentSources: result.model.goals.compactMap {
                    TrackingRegistry.suitableSources(metric: $0.target.metric, category: $0.category)
                        .first { TrackingSource.source($0)?.permission == .health }
                },
                includeSleep: false
            )
            #expect(result.requested == (expected.isEmpty ? [] : [expected]), "\(ids)")
            #expect(!result.requested.flatMap(\.self).contains(.healthSleep), "sleep is never implied by other commitments")
        }
    }

    @Test("Someone who picks nothing gets no Health prompt, and sleep is requested only when chosen or turned on")
    func sleepIsOptionalAndExplained() async throws {
        func run(_ ids: [String], sleep: Bool) async throws -> (requested: [[TrackingSourceID]], model: OnboardingViewModel) {
            let health = ScriptedAppleHealthProvider()
            let h = await harness(health: health)
            let viewModel = await model(h)
            await viewModel.advance()
            await identify(viewModel)
            await viewModel.advance()
            viewModel.toggleInterest(.fitness)
            await viewModel.advance()
            for id in ids {
                // The stock "Improve my sleep" starter is a yes/no check-in; a sleep commitment Health can
                // count is one with a duration, so that is what this builds.
                let suggestion = id == "sleep-hours"
                    ? GoalSuggestion(
                        id: id,
                        title: "Sleep 8 hours",
                        category: .sleep,
                        metric: .duration,
                        cadence: .daily,
                        options: [8],
                        suggested: 8
                    )
                    : try #require(GoalSuggestionCatalog.all.first { $0.id == id })
                viewModel.choose(suggestion)
                await viewModel.confirmGoal()
            }
            await viewModel.advance()
            await viewModel.refreshHealthStatus()
            viewModel.wantsSleep = sleep
            await viewModel.connectAppleHealth()
            return await (health.requestedSources, viewModel)
        }
        // Nothing picked, sleep off: nothing is asked, and the optional row is on offer, off.
        let none = try await run([], sleep: false)
        #expect(none.requested.isEmpty)
        #expect(none.model.healthSourcesToRequest.isEmpty)
        #expect(none.model.offersOptionalSleep)
        #expect(!none.model.wantsSleep, "sleep is off unless the person turns it on")
        #expect(none.model.scene == .circles)
        // Nothing picked, sleep turned on: only sleep.
        let sleepOnly = try await run([], sleep: true)
        #expect(sleepOnly.requested == [[.healthSleep]])
        // Tracked commitment plus the optional row: its reading, then sleep, nothing else.
        let both = try await run(["gym"], sleep: true)
        #expect(both.requested == [[.healthWorkouts, .healthSleep]])
        // A sleep commitment asks for sleep by itself, and the optional row is not offered twice.
        let sleeping = try await run(["sleep-hours"], sleep: false)
        #expect(sleeping.requested == [[.healthSleep]])
        #expect(!sleeping.model.offersOptionalSleep)
    }

    @Test("Apple Health is matched to every commitment it can count, and only those")
    func healthMatchesEachCommitment() async throws {
        let health = ScriptedAppleHealthProvider()
        let h = await harness(health: health)
        let viewModel = await model(h)
        await viewModel.advance()
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(.fitness)
        viewModel.toggleInterest(.reading)
        await viewModel.advance()
        for id in ["gym", "move", "read"] {
            try viewModel.choose(#require(GoalSuggestionCatalog.all.first { $0.id == id }))
            await viewModel.confirmGoal()
        }
        await viewModel.advance()
        #expect(viewModel.scene == .appleHealth)
        await viewModel.refreshHealthStatus()
        #expect(viewModel.healthMatchCount >= 2, "the workout goals can be counted by Health")
        #expect(viewModel.healthMatchCount < viewModel.goals.count, "reading cannot, and is not offered")
        viewModel.useHealthForGoal = true
        await viewModel.connectAppleHealth()
        func source(_ title: String) -> TrackingSourceID? {
            viewModel.goals.first { $0.title == title }?.trackingSource
        }
        #expect(source("Go to the gym consistently") != nil)
        #expect(source("Move every day") != nil)
        #expect(source("Read more") == nil, "a commitment Health can't count stays on manual check-ins")
        // Saved for real, not only on screen.
        let stored = try await h.dependencies.goals.goals(ownedBy: h.userID)
        #expect(stored.filter { $0.trackingSource != nil }.count == viewModel.healthMatchCount)
    }

    @Test("Apple Health asks once across resume and attaches a private source only after opt-in")
    func appleHealthOnboarding() async throws {
        let health = ScriptedAppleHealthProvider()
        let h = await harness(health: health)
        let viewModel = await model(h)
        await viewModel.advance()
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(.fitness)
        await viewModel.advance()
        try viewModel.choose(#require(viewModel.suggestions.first { $0.id == "gym" }))
        await viewModel.advance()
        await viewModel.advance()
        #expect(viewModel.scene == .appleHealth)
        let source = try #require(viewModel.suggestedHealthSource)
        #expect(source.id == .healthWorkouts)
        viewModel.useHealthForGoal = true
        await viewModel.connectAppleHealth()
        #expect(viewModel.healthStatus == .requested)
        #expect(viewModel.scene == .circles, "Connect moves straight on to the shared pod")
        #expect(viewModel.line.contains("data you choose to share"))
        let resumed = await model(h)
        #expect(resumed.scene == .circles)
        #expect(resumed.goal?.trackingSource == source.id)
        #expect(resumed.goal?.visibility == .private)
        resumed.back()
        #expect(resumed.scene == .appleHealth)
        await resumed.connectAppleHealth()
        #expect(resumed.scene == .circles)
        #expect(await health.requestCount == 1)
        let report = await TrackingCoordinator(dependencies: h.dependencies).sync()
        #expect(report.recorded == 0, "requested access with no data produces no progress")
        #expect(report.notes.contains { $0.contains("No new") })
        #expect(await TrackingCoordinator(dependencies: h.dependencies).status(for: source.id)?.lastSync == nil)
    }

    /// (interest picked, words typed instead of a suggestion)
    nonisolated static let firstCommitments: [(GoalCategory, String?)] = [
        (.fitness, nil),
        (.education, nil), // studying
        (.wellness, nil),
        (.music, nil),
        (.hobby, "Build a miniature greenhouse"), // a custom goal in the person's own words
    ]

    @Test("Apple Health is the next scene for any first commitment", arguments: firstCommitments)
    func appleHealthForEveryGoal(category: GoalCategory, customGoal: String?) async throws {
        let health = ScriptedAppleHealthProvider()
        let h = await harness(health: health)
        let viewModel = await model(h)
        try await reachAppleHealth(viewModel, category: category, customGoal: customGoal)
        #expect(viewModel.scene == .appleHealth, "accepting the commitment opens Apple Health, whatever the goal is")
        let goal = try #require(viewModel.goal)
        #expect(customGoal == nil || goal.title == customGoal)
        #expect(viewModel.line == "I can keep count while you get on with it.")
        // Something Health can count offers "Maybe later"; nothing to count is a plain Continue.
        #expect(viewModel.continueTitle == (viewModel.healthCategories.isEmpty ? "Continue" : "Maybe later"))
        #expect(viewModel.canContinue, "the step never blocks")
        #expect(viewModel.canGoBack)

        // Only the readings this commitment could use are listed, and would be asked for: none at all
        // for something checked in by hand, and never the whole set.
        let listed = viewModel.healthCategories.map(\.id)
        #expect(listed == viewModel.healthSourcesToRequest)
        #expect(listed.allSatisfy { TrackingSource.source($0)?.permission == .health })
        #expect(listed.count < 5)
        await viewModel.refreshHealthStatus()
        #expect(viewModel.canConnectAppleHealth)
        #expect(viewModel.healthNotice == nil)
        #expect(await health.requestCount == 0, "showing the step asks for nothing")

        // Closing the app on the step comes back to the step.
        let resumed = await model(h)
        #expect(resumed.scene == .appleHealth)
        #expect(!resumed.answeredAppleHealth)

        // Back goes to the commitment that was just saved, and forward returns here: never past it.
        resumed.back()
        #expect(resumed.scene == .firstGoal)
        #expect(resumed.goal?.id == goal.id)
        await resumed.advance()
        #expect(resumed.scene == .appleHealth)

        // "Maybe later" continues onboarding, asks for nothing and connects nothing.
        await resumed.advance()
        #expect(resumed.scene == .circles, "Apple Health is followed by the shared pod introduction")
        #expect(resumed.answeredAppleHealth)
        #expect(await health.requestCount == 0)
        #expect(resumed.goal?.trackingSource == nil, "the goal stays on manual check-ins")
        #expect(resumed.goal?.tracking == goal.tracking)

        let afterSkip = await model(h)
        #expect(afterSkip.scene == .circles, "an answered step is not asked again on resume")
        afterSkip.back()
        #expect(afterSkip.scene == .appleHealth, "but going back to it is always possible")
    }

    @Test("Milo stops thinking once he has shaped a goal typed in the person's own words")
    func miloSettlesAfterThinking() async throws {
        let h = await harness()
        let viewModel = await model(h)
        try await reachAppleHealth(viewModel, category: .hobby, customGoal: "Build a miniature greenhouse")
        #expect(viewModel.scene == .appleHealth)
        await viewModel.animator.finish()
        #expect(viewModel.animator.state != .thinking, "he is on the Apple Health step, not still working out the goal")
        await viewModel.advance()
        await viewModel.animator.finish()
        #expect(viewModel.animator.state != .thinking)
    }

    @Test("Connect makes one read-only request for every supported reading and moves on", arguments: firstCommitments)
    func connectForEveryGoal(category: GoalCategory, customGoal: String?) async throws {
        let health = ScriptedAppleHealthProvider()
        let h = await harness(health: health)
        let viewModel = await model(h)
        try await reachAppleHealth(viewModel, category: category, customGoal: customGoal)
        #expect(viewModel.scene == .appleHealth)
        await viewModel.refreshHealthStatus()
        #expect(viewModel.isHealthAuthorizationFixture, "package tests never touch the real Health store")
        let sources = viewModel.healthSourcesToRequest
        #expect(Set(sources).isSubset(of: Set(health.sourceIDs)))

        await viewModel.connectAppleHealth()
        if sources.isEmpty {
            // Everything here is checked in by hand: Health is not asked about anything.
            #expect(await health.requestCount == 0)
            #expect(await health.requestedSources.isEmpty)
        } else {
            // One request, naming exactly the readings these commitments use.
            #expect(await health.requestCount == 1)
            #expect(await health.requestedSources == [sources])
            #expect(viewModel.healthStatus == .requested)
        }
        #expect(viewModel.scene == .circles)
        #expect(viewModel.answeredAppleHealth)
        #expect(viewModel.goal?.trackingSource == nil, "connecting alone changes no goal: that takes the separate opt-in")
        #expect(viewModel.goal?.visibility == .private)

        // Back to the step and Connect again: already asked, so the system is not asked twice.
        viewModel.back()
        #expect(viewModel.scene == .appleHealth)
        await viewModel.refreshHealthStatus()
        await viewModel.connectAppleHealth()
        #expect(viewModel.scene == .circles)
        #expect(await health.requestCount == (sources.isEmpty ? 0 : 1))
        viewModel.back()
        viewModel.back()
        #expect(viewModel.scene == .firstGoal, "and back again reaches the commitment")
    }

    @Test("Real onboarding starts after sign-in at the introduction and still passes Apple Health")
    func signedInFlowOrder() async throws {
        let h = await harness()
        // RootView opens onboarding here: Milo's hello and sign-in are on the welcome screen before it.
        let viewModel = OnboardingViewModel(dependencies: h.dependencies, session: h.session, reduceMotion: true, initialScene: .name)
        await viewModel.start()
        #expect(viewModel.scene == .name)
        #expect(!viewModel.canGoBack, "there is no going back into sign-in")
        var visited: [OnboardingScene] = [viewModel.scene]
        await identify(viewModel) // the name, then on to the username
        visited.append(viewModel.scene)
        await viewModel.advance()
        visited.append(viewModel.scene)
        viewModel.toggleInterest(.programming)
        await viewModel.advance()
        visited.append(viewModel.scene)
        try viewModel.choose(#require(viewModel.suggestions.first { $0.category == .programming }))
        await viewModel.advance()
        await viewModel.advance()
        visited.append(viewModel.scene)
        await viewModel.advance()
        visited.append(viewModel.scene)
        await viewModel.advance()
        visited.append(viewModel.scene)
        viewModel.choose(.independently)
        await viewModel.advance()
        visited.append(viewModel.scene)
        #expect(visited == [.name, .username, .interests, .firstGoal, .appleHealth, .circles, .friends, .ready])
    }

    @Test("Without Apple Health the step still appears, says so plainly, and lets onboarding continue")
    func appleHealthUnavailable() async throws {
        // No Health provider at all (another platform), and a provider reporting an unsupported device.
        let unsupported = ScriptedAppleHealthProvider(status: .unavailable(reason: "Apple Health isn't available on this device."))
        for health in [nil, unsupported] as [ScriptedAppleHealthProvider?] {
            let h = await harness(health: health)
            let viewModel = await model(h)
            try await reachAppleHealth(viewModel, category: .fitness)
            #expect(viewModel.scene == .appleHealth, "unsupported devices still show the step")
            await viewModel.refreshHealthStatus()
            #expect(viewModel.healthStatus == .unavailable(reason: "Apple Health isn't available on this device."))
            #expect(viewModel.isAppleHealthUnavailable)
            #expect(!viewModel.canConnectAppleHealth)
            let notice = try #require(viewModel.healthNotice)
            #expect(notice.contains("Apple Health isn't available on this device."))
            #expect(notice.contains("manual check-ins"))
            #expect(viewModel.continueTitle == "Continue")
            #expect(!viewModel.healthCategories.isEmpty, "what Health could offer for these commitments is still described")

            await viewModel.connectAppleHealth()
            #expect(viewModel.scene == .appleHealth, "Connect does nothing here")
            #expect(await unsupported.requestCount == 0)
            await viewModel.advance()
            #expect(viewModel.scene == .circles)
            #expect(viewModel.goal?.trackingSource == nil)
        }
    }

    @Test("An older unfinished draft is offered Apple Health without losing its answers")
    func legacyDraftRevisitsHealth() async throws {
        let h = await harness()
        // Written by a build that still had the customize scene and no Apple Health step.
        let json = #"""
        {"schemaVersion":1,"scene":"personalize","displayName":"Alex Rivera","handle":"alex.r","interests":["education"],
         "appearance":{"colorID":"matcha","accessoryID":"glasses"}}
        """#
        let draft = try JSONDecoder().decode(OnboardingDraft.self, from: Data(json.utf8))
        #expect(draft.appearance.accessoryID == "glasses")
        await h.drafts.save(draft, for: h.userID)
        let resumed = await model(h)
        #expect(resumed.scene == .appleHealth)
        #expect(resumed.displayName == "Alex Rivera")
        #expect(resumed.interests == [.education])
        #expect(resumed.appearance.accessoryID == "glasses")
        await resumed.advance()
        #expect(resumed.scene == .circles, "the customize scene it stopped on no longer exists")
        let current = await model(h)
        #expect(current.scene == .circles)
        #expect(current.appearance.accessoryID == "glasses", "a look chosen before is carried through, not dropped")
    }

    @Test("Resume recovers a first goal saved before its draft pointer")
    func recoversFirstGoalAfterInterruption() async throws {
        let h = await harness()
        let viewModel = await model(h)
        await viewModel.advance()
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(.music)
        await viewModel.advance()
        let earlier = try #require(await h.drafts.draft(for: h.userID))
        try viewModel.choose(#require(viewModel.suggestions.first { $0.id == "guitar" }))
        await viewModel.confirmGoal()
        let id = try #require(viewModel.goal?.id)

        await h.drafts.save(earlier, for: h.userID)
        let resumed = await model(h)
        #expect(resumed.goal?.id == id)
        #expect(try await h.dependencies.goals.goals(ownedBy: h.userID).count == 1)
        #expect(resumed.scene == .firstGoal)
        await resumed.advance()
        #expect(resumed.scene == .appleHealth, "a recovered goal continues to Apple Health like any other")
    }

    @Test("Apple Health failures and unsupported devices leave manual tracking available")
    func appleHealthFailure() async throws {
        let unavailable = TrackingAuthorization.unavailable(reason: "Health unavailable")
        for (initial, expectedCalls) in [(TrackingAuthorization.notDetermined, 1), (unavailable, 0)] {
            let health = ScriptedAppleHealthProvider(status: initial, result: unavailable)
            let h = await harness(health: health)
            let viewModel = await model(h)
            await viewModel.advance()
            await identify(viewModel)
            await viewModel.advance()
            viewModel.toggleInterest(.fitness)
            await viewModel.advance()
            try viewModel.choose(#require(GoalSuggestionCatalog.all.first { $0.id == "gym" }))
            await viewModel.confirmGoal()
            await viewModel.advance()
            await viewModel.refreshHealthStatus()
            await viewModel.connectAppleHealth()
            #expect(viewModel.healthStatus == unavailable)
            #expect(viewModel.scene == .appleHealth, "an error leaves Maybe later available")
            #expect(viewModel.healthNotice?.contains("Health unavailable") == true, "the reason is on screen")
            // A request that failed can be tried again; a device without Health cannot.
            #expect(viewModel.canConnectAppleHealth == (initial == .notDetermined))
            #expect(viewModel.isAppleHealthUnavailable == (initial != .notDetermined))
            #expect(await health.requestCount == expectedCalls)
            await viewModel.advance()
            #expect(viewModel.scene == .circles)
        }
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
        #expect(!viewModel.canContinue, "a name is needed")

        // The name is its own screen.
        viewModel.displayName = "Alex Rivera"
        viewModel.nameSettled()
        #expect(viewModel.line == "Nice to meet you, Alex!")
        #expect(viewModel.canContinue)
        await viewModel.advance()

        // And so is the username, checked live.
        #expect(viewModel.scene == .username)
        #expect(viewModel.handle == "alex.rivera", "username suggested from the sign-up email")
        #expect(!viewModel.canContinue, "the username hasn't been checked yet")
        viewModel.handle = "alex.r"
        await viewModel.checkHandle()
        #expect(viewModel.handleStatus == .available)
        #expect(viewModel.line == "@alex.r is all yours.")
        await viewModel.advance()

        #expect(viewModel.scene == .interests)
        #expect(!viewModel.canContinue)
        viewModel.toggleInterest(.music)
        #expect(viewModel.line == "Now we've got a soundtrack.")
        #expect(viewModel.garden.leaves.map(\.id) == ["music"], "each pick grows its own leaf")
        viewModel.toggleInterest(.reading)
        #expect(viewModel.interests == [.music, .reading])
        #expect(viewModel.garden.leaves.map(\.id) == ["music", "reading"])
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
        #expect(viewModel.scene == .firstGoal, "accepting adds the commitment and returns to the list, so more can be added")
        #expect(viewModel.continueTitle == "Continue")
        await viewModel.advance()
        #expect(viewModel.scene == .appleHealth, "Continue opens Apple Health")
        let goal = try #require(viewModel.goal)
        #expect(try await h.dependencies.goals.goals(ownedBy: h.userID).map(\.id) == [goal.id], "the goal is in the real repository")
        #expect(goal.target == GoalTarget(metric: .duration, value: 20 * 60, cadence: .daily))
        #expect(goal.visibility == .private)

        #expect(viewModel.line == "I can keep count while you get on with it.")
        #expect(viewModel.continueTitle == (viewModel.healthCategories.isEmpty ? "Continue" : "Maybe later"))
        #expect(!viewModel.garden.hasBud && !viewModel.garden.hasSupport, "no bud or cane appears that nobody asked for")
        #expect(viewModel.garden.peas.count == 1, "the saved goal is a pea on the plant")
        await viewModel.advance()

        #expect(viewModel.scene == .circles, "no stop to customize Milo: the shared pod comes next")
        #expect(viewModel.style == MiloStyle(.default))
        #expect(viewModel.line == "Growing on your own is great...")
        #expect(viewModel.garden.gathering == .none, "nobody joins the garden until the person says how they want to grow")
        viewModel.circlesArrived()
        viewModel.finishDialogue()
        #expect(viewModel.line == "Things are better with your people.")
        #expect(viewModel.canContinue, "how to grow is a choice, not a requirement")
        viewModel.choose(.independently)
        #expect(viewModel.garden.gathering == .alone)
        viewModel.choose(.withFriends)
        #expect(viewModel.garden.gathering == .friends)
        viewModel.choose(.findCommunity)
        #expect(viewModel.garden.gathering == .circle, "the garden follows the choice, and changes with it")
        await viewModel.advance()

        #expect(viewModel.scene == .friends)
        #expect(viewModel.canContinue)
        await viewModel.advance()

        // There is no separate habit-education page: the ending tells that story.
        #expect(viewModel.scene == .ready)
        #expect(viewModel.line == "Look what we've started.")
        #expect(viewModel.continueTitle == "I'm InIt")
        #expect(viewModel.endingHasBegun, "the ending clock starts when the scene does")
        #expect(!viewModel.canGoBack, "the time-lapse cannot be backed out of")
        #expect(viewModel.garden.hasPod)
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
        #expect(profile.miloAppearance == .default, "Milo starts as himself; the wardrobe is where he changes")
        #expect(h.session.landingTab == .today, "the saved goal is on Today")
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
        #expect(viewModel.scene == .username, "continuing is refused while the username is taken")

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
        #expect(first.scene == .appleHealth)
        await first.advance() // Maybe later
        #expect(first.scene == .circles)
        first.choose(.withFriends)
        await first.advance()
        #expect(first.scene == .friends)
        await first.advance()
        #expect(first.scene == .ready)

        // The app is closed and reopened: a fresh view model over the same stores.
        let second = await model(h)
        #expect(second.scene == .ready, "back where they stopped")
        #expect(second.displayName == "Alex Rivera")
        #expect(second.handle == "alex.r")
        #expect(second.interests == [.fitness])
        #expect(second.goal?.id == first.goal?.id, "the goal made earlier is shown, not recreated")
        #expect(second.participation == .withFriends)
        #expect(second.answeredAppleHealth, "the Apple Health answer is remembered, so the step isn't repeated")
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

        // Adding another keeps the first: commitments accumulate, each its own real goal.
        viewModel.changeGoal()
        viewModel.customGoalTitle = "learn how to play guitar"
        await viewModel.proposeCustomGoal()
        #expect(viewModel.suggestion?.title == "learn how to play guitar", "their words are kept as the title")
        await viewModel.confirmGoal()
        #expect(!viewModel.isChangingGoal, "confirming closes the picker")
        let stored = try await h.dependencies.goals.goals(ownedBy: h.userID)
        #expect(stored.count == 2)
        #expect(viewModel.goal?.id == original.id, "the first stays the first")
        #expect(Set(stored.map(\.title)) == [original.title, "learn how to play guitar"])

        // Editing an existing commitment changes that goal, never a copy.
        viewModel.editCommitment(original.id)
        #expect(viewModel.editingGoalID == original.id)
        viewModel.stepCommitment(1)
        await viewModel.confirmGoal()
        let afterEdit = try await h.dependencies.goals.goals(ownedBy: h.userID)
        #expect(afterEdit.count == 2, "editing did not add a goal")
        #expect(afterEdit.first { $0.id == original.id }?.target.value != original.target.value)
    }

    @Test("Interests grow leaves left, right, left, right, each higher than the last; a freed slot is reused")
    func leavesAlternate() async {
        let h = await harness()
        let viewModel = await model(h)
        for category in [GoalCategory.music, .reading, .fitness, .sleep] {
            viewModel.toggleInterest(category)
        }
        func leaves() -> [(GoalCategory, Double, Double)] {
            viewModel.interests.map { category in
                let slot = viewModel.leafSlots[category] ?? -1
                return (category, GardenState.leafSide(slot: slot), GardenState.leafPosition(slot: slot))
            }
        }
        let first = leaves()
        #expect(first.map(\.1) == [-1, 1, -1, 1], "left, right, left, right")
        for (low, high) in zip(first, first.dropFirst()) {
            #expect(high.2 > low.2, "\(high.0) is higher than \(low.0)")
        }
        // Taking the second one back frees its slot and moves nothing else; the next pick takes it.
        viewModel.toggleInterest(.reading)
        let kept = leaves()
        #expect(kept.map(\.0) == [.music, .fitness, .sleep])
        #expect(kept[0].1 == first[0].1 && kept[0].2 == first[0].2)
        #expect(kept[1].1 == first[2].1 && kept[1].2 == first[2].2, "fitness did not move")
        viewModel.toggleInterest(.relationships)
        #expect(viewModel.leafSlots[.relationships] == 1, "the freed slot is reused")
        #expect(viewModel.leafSlots[.fitness] == 2 && viewModel.leafSlots[.sleep] == 3)
    }

    @Test("Several commitments: stable pea slots, no duplicates, removal leaves the others alone")
    func multipleCommitments() async throws {
        let h = await harness()
        let viewModel = await model(h)
        await viewModel.advance()
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(.reading)
        viewModel.toggleInterest(.fitness)
        await viewModel.advance()

        func add(_ id: String) async throws {
            try viewModel.choose(#require(GoalSuggestionCatalog.all.first { $0.id == id }))
            await viewModel.confirmGoal()
        }
        try await add("read")
        try await add("gym")
        try await add("move")
        #expect(viewModel.goals.count == 3)
        // A pea is identified by the leaf it hangs beside and its place there.
        func places() -> [String: String] {
            Dictionary(uniqueKeysWithValues: viewModel.garden.peas.map { ($0.id, "\($0.anchorSlot ?? -1)#\($0.index)") })
        }
        let before = places()
        #expect(Set(before.values).count == 3, "no two peas share a place")
        // Reading and fitness are different interests, so they hang beside different leaves; two
        // fitness commitments hang beside the same one, at different places.
        let readSlot = try #require(viewModel.leafSlots[.reading])
        let fitSlot = try #require(viewModel.leafSlots[.fitness])
        let peas = viewModel.garden.peas
        let read = try #require(viewModel.goals.first { $0.title == "Read more" })
        #expect(peas.first { $0.id == read.id.description }?.anchorSlot == readSlot)
        #expect(peas.filter { $0.anchorSlot == fitSlot }.count == 2)
        #expect(Set(peas.filter { $0.anchorSlot == fitSlot }.map(\.index)).count == 2)

        // The same commitment twice is one goal.
        try await add("gym")
        #expect(viewModel.goals.count == 3, "adding the same commitment again edits it")
        #expect(try await h.dependencies.goals.goals(ownedBy: h.userID).count == 3)
        #expect(places() == before, "nothing moved")

        // Removing one takes away only its pea; the others stay exactly where they were.
        let gym = try #require(viewModel.goals.first { $0.title == "Go to the gym consistently" })
        await viewModel.removeCommitment(gym.id)
        #expect(viewModel.goals.count == 2)
        var after = places()
        #expect(after[gym.id.description] == nil)
        for (id, place) in after {
            #expect(before[id] == place, "a remaining pea did not move")
        }
        // It is archived, not erased, and adding it again takes a free place at the same leaf.
        let archived = try await h.dependencies.goals.goal(id: gym.id)
        #expect(archived.isArchived)
        try await add("gym")
        #expect(viewModel.goals.count == 3)
        after = places()
        #expect(Set(after.values).count == 3)
        #expect(after[gym.id.description]?.hasPrefix("\(fitSlot)#") == true)

        // An interrupted onboarding comes back with the same goals, and a resume makes no copies.
        let resumed = await model(h)
        #expect(Set(resumed.goals.map(\.id)) == Set(viewModel.goals.map(\.id)))
        let stored = try await h.dependencies.goals.goals(ownedBy: h.userID).filter { !$0.isArchived }
        #expect(stored.count == 3)
    }

    @Test("Eight commitments on one interest hang on the same leaf without overlapping")
    func eightPeasOnOneLeaf() async throws {
        let h = await harness()
        let viewModel = await model(h)
        await viewModel.advance()
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(.fitness)
        await viewModel.advance()
        for index in 0 ..< OnboardingViewModel.maximumCommitments {
            viewModel.customGoalTitle = "Fitness habit \(index)"
            await viewModel.proposeCustomGoal()
            await viewModel.confirmGoal()
        }
        let peas = viewModel.garden.peas
        #expect(peas.count == 8)
        let leaf = try #require(viewModel.leafSlots[.fitness])
        #expect(peas.allSatisfy { $0.anchorSlot == leaf }, "all beside the one fitness leaf")
        #expect(Set(peas.map(\.index)) == Set(0 ..< 8), "each at its own spot")
        // Their positions are pairwise at least a pea apart.
        let spots = peas.map { GardenState.peaOffset(index: $0.index) }
        for (i, a) in spots.enumerated() {
            for b in spots.dropFirst(i + 1) {
                #expect(((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot() >= 9)
            }
        }
        // Taking one away leaves the seven others exactly where they were.
        let before = Dictionary(uniqueKeysWithValues: peas.map { ($0.id, $0.index) })
        let gone = try #require(viewModel.goals.dropFirst(3).first)
        await viewModel.removeCommitment(gone.id)
        let after = Dictionary(uniqueKeysWithValues: viewModel.garden.peas.map { ($0.id, $0.index) })
        #expect(after.count == 7 && after[gone.id.description] == nil)
        for (id, index) in after {
            #expect(before[id] == index)
        }
    }

    @Test("Onboarding takes at most eight commitments")
    func commitmentCap() async {
        let h = await harness()
        let viewModel = await model(h)
        await viewModel.advance()
        await identify(viewModel)
        await viewModel.advance()
        viewModel.toggleInterest(.reading)
        await viewModel.advance()
        for index in 0 ..< (OnboardingViewModel.maximumCommitments + 2) {
            viewModel.customGoalTitle = "Habit number \(index)"
            await viewModel.proposeCustomGoal()
            await viewModel.confirmGoal()
        }
        #expect(viewModel.goals.count == OnboardingViewModel.maximumCommitments)
        #expect(viewModel.errorMessage?.contains("plenty") == true)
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
        #expect(skip.scene == .appleHealth)
        await skip.refreshHealthStatus()
        #expect(skip.healthStatus == .unavailable(reason: "Apple Health isn't available on this device."))
        await skip.advance()
        #expect(skip.scene == .circles)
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

    @Test("Onboarding doesn't stop to customize Milo: Apple Health leads to the shared pod, and Milo starts as himself")
    func noCustomizeStep() async throws {
        #expect(OnboardingScene.flow == [
            .meetMilo,
            .name,
            .username,
            .interests,
            .firstGoal,
            .appleHealth,
            .circles,
            .friends,
            .ready
        ])
        let h = await harness()
        let viewModel = await model(h)
        try await reachAppleHealth(viewModel, category: .music)
        #expect(viewModel.scene == .appleHealth)
        await viewModel.advance()
        #expect(viewModel.scene == .circles)
        #expect(viewModel.appearance == .default)
        await viewModel.advance()
        viewModel.choose(.independently)
        await viewModel.advance() // friends
        await viewModel.advance() // habit education
        await viewModel.advance() // ready: the ending
        await viewModel.advance() // finish
        let profile = try await h.dependencies.profiles.profile(for: h.userID)
        #expect(profile.hasCompletedOnboarding)
        #expect(profile.miloAppearance == .default, "the wardrobe, not onboarding, is where Milo's look changes")
    }

    @Test("Today opens after onboarding for every participation preference")
    func landing() async {
        for preference in ParticipationPreference.allCases {
            let h = await harness()
            let viewModel = await model(h)
            await viewModel.advance()
            await identify(viewModel, handle: "user.\(preference.rawValue.lowercased())")
            await viewModel.advance()
            viewModel.toggleInterest(.music)
            await viewModel.advance() // interests
            await viewModel.advance() // skip goal
            await viewModel.advance() // skip Apple Health
            await viewModel.advance() // circles
            viewModel.choose(preference)
            await viewModel.advance() // friends
            await viewModel.advance() // habit
            await viewModel.advance() // ready
            await viewModel.advance() // finish
            #expect(h.session.landingTab == .today, "\(preference) should still open Today")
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
        #expect(viewModel.scene == .username)
        #expect(viewModel.handle == "alex.r")
        viewModel.back()
        #expect(viewModel.scene == .name)
        #expect(viewModel.displayName == "Alex Rivera")
        #expect(viewModel.handleStatus == .available)
        await viewModel.advance()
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
