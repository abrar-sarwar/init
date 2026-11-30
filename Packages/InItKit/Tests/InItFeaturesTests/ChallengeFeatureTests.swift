import Foundation
import InItCore
import InItFeatures
import InItFixtures
import Testing

@Suite("Challenge features")
@MainActor
struct ChallengeFeatureTests {
    private var now: Date {
        DevelopmentFixtures.referenceDate
    }

    private func focusChallenge(_ deps: AppDependencies) async throws -> Challenge {
        try #require(await deps.challenges.discoverableChallenges().first { $0.title == "100 hours of focus" })
    }

    @Test("Joining brings a goal, progress recorded on it counts, and achievements unlock cosmetics")
    func joinAndContribute() async throws {
        let deps = AppDependencies.preview
        let challenge = try await focusChallenge(deps)
        let model = ChallengeDetailViewModel(challengeID: challenge.id, dependencies: deps)
        await model.load()
        let before = try #require(model.detail)
        #expect(before.participants.count == 3 && !before.isParticipant)
        #expect(before.progress.total > 0, "sample members have real entries behind the total")
        #expect(before.progress.isRanked, "this circle opted into a contributor board")
        #expect(before.eligibleGoals.map(\.id) == [DevelopmentFixtures.spanishGoal.id], "only the duration goal in a counted category fits")

        #expect(await model.join())
        let joined = try #require(model.detail)
        #expect(joined.isParticipant && joined.participants.count == 4)
        let earned = await deps.achievements.earned(for: deps.currentUserID).map(\.achievementID)
        #expect(earned.contains(.firstChallenge))
        #expect(await deps.achievements.ownedCosmetics(for: deps.currentUserID).contains(CosmeticRef(.outfit, "cowboy")))

        // A focus session on the goal that was brought moves the shared total.
        try await deps.goals.record(ProgressEntry(
            goalID: DevelopmentFixtures.spanishGoal.id, value: 1800, recordedAt: now.addingTimeInterval(-120), source: .timer
        ))
        await model.load()
        let after = try #require(model.detail)
        #expect(after.progress.total == joined.progress.total + 1800)
        // Progress from earlier on the day of joining counts too, so compare with what was there.
        #expect(after.ownStanding?.contribution == (joined.ownStanding?.contribution ?? 0) + 1800)
        #expect(after.ownStanding?.rank != nil)
        let summary = await AchievementCenter(dependencies: deps).refresh()
        #expect(summary.earned.map(\.achievementID).contains(.firstContribution))

        // Joining again changes nothing; leaving keeps the goal and its progress.
        #expect(await model.join())
        #expect(model.detail?.participants.count == 4)
        await model.leave()
        #expect(model.detail?.isParticipant == false)
        #expect(try await deps.goals.entries(for: DevelopmentFixtures.spanishGoal.id).contains { $0.value == 1800 })
    }

    @Test("Members who aren't admins can't create or change a circle's challenges")
    func unauthorized() async throws {
        let deps = AppDependencies.preview
        // The fixture user is a plain member of Language Learners.
        let editor = ChallengeEditorViewModel(dependencies: deps, circle: DevelopmentFixtures.languageLearners)
        editor.title = "Sneaky challenge"
        editor.targetText = "10"
        #expect(await editor.save() == nil)
        #expect(editor.validationMessage == ChallengeError.notAllowed.errorDescription)
        #expect(await deps.challenges.challenges(in: DevelopmentFixtures.languageLearners.id).count == 1, "nothing was added")

        let existing = try #require(await deps.challenges.challenges(in: DevelopmentFixtures.languageLearners.id).first)
        let edit = ChallengeEditorViewModel(dependencies: deps, circle: DevelopmentFixtures.languageLearners, challenge: existing)
        edit.title = "Renamed by a member"
        #expect(await edit.save() == nil)
        #expect(try await deps.challenges.challenge(id: existing.id).title == existing.title)
        let detail = ChallengeDetailViewModel(challengeID: existing.id, dependencies: deps)
        await detail.load()
        #expect(detail.detail?.canManage == false)
        #expect(await detail.delete() == false)
    }

    @Test("An admin can configure every part of a challenge, and sensitive choices switch ranking off")
    func editor() async throws {
        var deps = AppDependencies.preview
        let circle = InItCore.Circle(name: "Admin circle", ownerID: deps.currentUserID, focusCategories: [.programming])
        deps.challenges = ChallengeLedger(access: { _, _ in ChallengeLedger.CircleAccess(circle: circle, role: .owner) })
        let editor = ChallengeEditorViewModel(dependencies: deps, circle: circle)
        #expect(await editor.save() == nil, "a name is required")
        editor.title = "Ship week"
        editor.detail = "Build something small every day."
        editor.kind = .competitive
        editor.measureKind = .sessions
        editor.unitLabel = "builds"
        editor.targetText = "7"
        editor.toggle(.programming)
        editor.evidenceRule = .recorded
        editor.memberLimitText = "12"
        editor.visibility = .public
        editor.rewardDescription = "Winner picks the next theme"
        let saved = try #require(await editor.save())
        #expect(saved.kind == .competitive && saved.measure == .sessions(unitLabel: "builds") && saved.target == 7)
        #expect(saved.memberLimit == 12 && saved.visibility == .public && saved.evidenceRule == .recorded)
        #expect(await deps.challenges.discoverableChallenges().map(\.id) == [saved.id])

        // Adding a sensitive category removes the competitive option entirely.
        editor.toggle(.recovery)
        #expect(!editor.rankingAllowed)
        #expect(editor.kind == .collective)
        #expect(!editor.availableKinds.contains(.competitive))
        editor.memberLimitText = "many"
        #expect(editor.build() == nil)
    }

    @Test("Challenge text never puts incompatible units together")
    func formatting() {
        #expect(ChallengeFormatter.amount(5400, measure: .duration) == "1.5 h")
        #expect(ChallengeFormatter.amount(1500, measure: .duration) == "25 min")
        #expect(ChallengeFormatter.amount(0.856, measure: .commitment) == "86%")
        #expect(ChallengeFormatter.amount(12, measure: .sessions(unitLabel: "sessions")) == "12 sessions")
    }

    @Test("Circle boards need the circle to have opted in and are members-only")
    func circleBoards() async {
        let deps = AppDependencies.preview
        let quiet = CircleLeaderboardViewModel(circle: DevelopmentFixtures.languageLearners, dependencies: deps)
        #expect(!quiet.isAvailable)
        let sensitive = InItCore.Circle(name: "Money", ownerID: deps.currentUserID, focusCategories: [.finance], leaderboardEnabled: true)
        #expect(!CircleLeaderboardViewModel(circle: sensitive, dependencies: deps).isAvailable, "opting in can't override the safety rule")
        let study = CircleLeaderboardViewModel(circle: DevelopmentFixtures.studyLockIn, dependencies: deps)
        #expect(study.isAvailable)
        await study.load()
        #expect(study.board == nil, "preview has no circle store, so nothing is shown rather than guessed")
    }
}
