import Foundation
import InItCore
import Testing

@Suite("Starter goals and the onboarding draft")
struct GoalSuggestionTests {
    private let now = Date(timeIntervalSince1970: 1_796_288_400)

    @Test("Suggestions follow the interests that were explicitly picked, in the order picked")
    func followInterests() {
        let picks = GoalSuggestionCatalog.suggestions(for: [.music, .reading], limit: 8)
        #expect(picks.first?.category == .music)
        #expect(picks[1].category == .reading)
        #expect(picks.count == 8, "always a useful handful")
        #expect(Set(picks.map(\.id)).count == picks.count, "no duplicates")
        let none = GoalSuggestionCatalog.suggestions(for: [], limit: 8)
        #expect(
            none.map(\.id) == ["gym", "study", "guitar", "read", "app", "sleep", "save", "language"],
            "with nothing picked, a well-rounded general set is offered"
        )
    }

    @Test("Every interest offered in onboarding has at least one starter goal")
    func coverage() {
        for category in GoalCategory.interestOptions {
            let has = GoalSuggestionCatalog.all.contains { $0.category == category }
            #expect(has, "\(category) has no starter goal")
        }
    }

    @Test("Learning guitar starts at fifteen minutes a day, and can be stepped up or down")
    func guitar() throws {
        let guitar = try #require(GoalSuggestionCatalog.all.first { $0.id == "guitar" })
        #expect(guitar.title == "Learn guitar")
        #expect(guitar.summary(for: guitar.suggested) == "15 minutes a day")
        #expect(guitar.stepped(from: 15, by: 1) == 20)
        #expect(guitar.stepped(from: 15, by: -1) == 10)
        #expect(guitar.stepped(from: 5, by: -1) == 5, "never below the smallest option")
        #expect(guitar.stepped(from: 60, by: 1) == 60)
        #expect(guitar.isAdjustable)
    }

    @Test("Summaries read naturally for every kind of commitment")
    func summaries() throws {
        let gym = try #require(GoalSuggestionCatalog.all.first { $0.id == "gym" })
        #expect(gym.summary(for: 3) == "3 sessions a week")
        #expect(gym.summary(for: 1) == "1 session a week")
        let read = try #require(GoalSuggestionCatalog.all.first { $0.id == "read" })
        #expect(read.summary(for: 10) == "10 pages a day")
        let sleep = try #require(GoalSuggestionCatalog.all.first { $0.id == "sleep" })
        #expect(sleep.summary(for: 1) == "once a day")
        #expect(!sleep.isAdjustable)
        #expect(GoalSuggestion.custom(title: "Juggle").summary(for: 1) == "1 minute a day")
    }

    @Test("Accepting a suggestion builds a real, valid, private goal")
    func makesRealGoals() throws {
        let owner = UserID()
        for suggestion in GoalSuggestionCatalog.all {
            let goal = suggestion.makeGoal(ownerID: owner, now: now)
            #expect(goal.ownerID == owner)
            #expect(goal.title == suggestion.title)
            #expect(goal.target.value > 0)
            #expect(goal.visibility == .private, "goals are private until the person shares them")
            #expect(goal.createdAt == now)
        }
        let guitar = try #require(GoalSuggestionCatalog.all.first { $0.id == "guitar" })
        let twenty = guitar.makeGoal(ownerID: owner, amount: 20, now: now)
        #expect(twenty.target == GoalTarget(metric: .duration, value: 20 * 60, cadence: .daily), "minutes are stored as seconds")
        let save = try #require(GoalSuggestionCatalog.all.first { $0.id == "save" })
        #expect(save.makeGoal(ownerID: owner, now: now).category.isSensitiveByDefault)
    }

    @Test("A proposal from Milo's provider becomes an adjustable suggestion")
    func fromProposal() {
        let proposal = GoalProposal(
            title: "Practice 20 minutes a day",
            category: .music,
            target: GoalTarget(metric: .duration, value: 20 * 60, cadence: .daily),
            rationale: "",
            milestones: []
        )
        let suggestion = GoalSuggestion(proposal: proposal)
        #expect(suggestion.suggested == 20)
        #expect(suggestion.options.contains(20))
        #expect(suggestion.summary(for: suggestion.suggested) == "20 minutes a day")
        #expect(suggestion.target(for: 20) == proposal.target)
    }

    // MARK: Draft

    @Test("An interrupted onboarding resumes where it stopped")
    func draftRoundTrip() throws {
        let draft = OnboardingDraft(
            scene: .circles,
            displayName: "Alex Rivera",
            handle: "alex",
            interests: [.music, .reading],
            goalID: GoalID(),
            answeredAppleHealth: true,
            appearance: MiloAppearance(colorID: "peach", hatID: "beanie"),
            participation: nil,
            updatedAt: now
        )
        let data = try JSONEncoder().encode(draft)
        let restored = try JSONDecoder().decode(OnboardingDraft.self, from: data)
        #expect(restored == draft)
        #expect(restored.resumeScene == .circles)
    }

    @Test("Nobody resumes past Apple Health without having answered it", arguments: [
        OnboardingScene.circles, .participation, .ready
    ])
    func draftNeverSkipsAppleHealth(scene: OnboardingScene) {
        let unanswered = OnboardingDraft(scene: scene, displayName: "Alex", handle: "alex", interests: [.programming])
        #expect(unanswered.resumeScene == .appleHealth)
        var answered = unanswered
        answered.answeredAppleHealth = true
        #expect(answered.resumeScene == scene)
        #expect(OnboardingDraft(scene: .appleHealth, displayName: "Alex", handle: "alex", interests: [.music]).resumeScene == .appleHealth)
        #expect(OnboardingDraft(scene: .firstGoal, displayName: "Alex", handle: "alex", interests: [.music]).resumeScene == .firstGoal)
    }

    @Test("Drafts from builds without the step, or with the old customize scene, come back to Apple Health")
    func legacyDrafts() throws {
        // Schema 1 had no Apple Health step; schema 2 could pass it without recording an answer.
        for version in [1, 2] {
            for scene in ["personalize", "circles", "participation", "ready"] {
                let json = #"{"schemaVersion":\#(version),"scene":"\#(scene)","displayName":"Alex","handle":"alex","interests":["education"]}"#
                let draft = try JSONDecoder().decode(OnboardingDraft.self, from: Data(json.utf8))
                #expect(!draft.answeredAppleHealth)
                #expect(draft.resumeScene == .appleHealth, "schema \(version) draft at \(scene)")
            }
        }
        // The customize scene is gone: a draft that stopped there carries on at the scene after it.
        let json = #"{"schemaVersion":2,"scene":"personalize","answeredAppleHealth":true,"displayName":"Alex","handle":"alex","interests":["music"]}"#
        let customizing = try JSONDecoder().decode(OnboardingDraft.self, from: Data(json.utf8))
        #expect(customizing.scene == .circles)
        #expect(customizing.resumeScene == .circles)
    }

    @Test("A draft missing answers a later scene needs goes back to the scene that asks for them")
    func draftResumesSafely() {
        #expect(OnboardingDraft(scene: .circles, displayName: "", handle: "").resumeScene == .name)
        #expect(
            OnboardingDraft(scene: .circles, displayName: "Alex", handle: "x").resumeScene == .username,
            "an invalid username is asked again, on its own screen"
        )
        #expect(OnboardingDraft(scene: .ready, displayName: "Alex", handle: "alex", interests: []).resumeScene == .interests)
        #expect(OnboardingDraft(scene: .meetMilo).resumeScene == .meetMilo)
        #expect(OnboardingDraft(scene: .name).resumeScene == .name)
        #expect(
            OnboardingDraft(scene: .ready, displayName: "Alex", handle: "alex", interests: [.music], answeredAppleHealth: true)
                .resumeScene == .ready
        )
    }

    @Test("A draft from another build still opens: unknown fields and values are dropped, not fatal")
    func draftTolerance() throws {
        let json = #"{"scene":"a-scene-from-the-future","displayName":"Alex","handle":"alex","interests":["music","telepathy"],"extra":true}"#
        let draft = try JSONDecoder().decode(OnboardingDraft.self, from: Data(json.utf8))
        #expect(draft.scene == .meetMilo)
        #expect(draft.interests == [.music])
        #expect(draft.appearance == .default)
        #expect(try JSONDecoder().decode(OnboardingDraft.self, from: Data("{}".utf8)).displayName.isEmpty)
    }

    @Test("Username suggestions come from the name or the email and are always valid")
    func handles() {
        #expect(UserProfile.suggestedHandle(from: "jordan.lee@example.com") == "jordan.lee")
        #expect(UserProfile.suggestedHandle(from: "Jordan Lee") == "jordan.lee")
        #expect(UserProfile.suggestedHandle(from: "a@example.com") == nil, "too short to be a username")
        #expect(UserProfile.suggestedHandle(from: "...") == nil)
        let long = UserProfile.suggestedHandle(from: "a.very.long.email.address.indeed@example.com")
        #expect(long.map(UserProfile.isValidHandle) == true)
    }

    @Test("An hour or more is said in hours: sleep reads 7 hours a day, not 420 minutes")
    func durationsReadInHours() {
        let sleep = GoalSuggestion.custom(title: "Sleep")
        #expect(GoalSuggestion.duration(minutes: 420) == "7 hours")
        #expect(GoalSuggestion.duration(minutes: 60) == "1 hour")
        #expect(GoalSuggestion.duration(minutes: 90) == "1 hour 30 minutes")
        #expect(GoalSuggestion.duration(minutes: 45) == "45 minutes")
        #expect(sleep.summary(for: 1) == "1 minute a day")
    }
}
