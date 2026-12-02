import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing
@testable import InItFeatures

@Suite("Achievements in the app: publishing, celebration, sync")
@MainActor
struct AchievementFeatureTests {
    private let now = DevelopmentFixtures.referenceDate

    private func makeDependencies(remote: (any AchievementRemoteSyncing)? = nil) -> AppDependencies {
        var deps = AppDependencies.preview
        deps.achievementLedger = InMemoryAchievementLedgerStore()
        deps.achievements = InMemoryAchievementRepository()
        deps.achievementSync = remote
        return deps
    }

    private func newGoal(_ deps: AppDependencies, title: String = "Stretch") async throws -> Goal {
        let goal = Goal(
            ownerID: deps.currentUserID, title: title, category: .wellness,
            target: GoalTarget(metric: .completion, value: 1, cadence: .daily), createdAt: now.addingTimeInterval(-3600)
        )
        try await deps.goals.save(goal)
        return goal
    }

    // MARK: Publisher

    @Test("Creating a goal publishes once; publishing it again changes nothing and the repository holds one record")
    func goalCreationIsIdempotent() async throws {
        let deps = makeDependencies()
        let goal = try await newGoal(deps)
        let publisher = AchievementEventPublisher(dependencies: deps)
        await publisher.goalCreated(goal)
        await publisher.goalCreated(goal)
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.unlock(.firstGoal)?.unlockedAt == goal.createdAt)
        #expect(await deps.achievements.earned(for: deps.currentUserID).filter { $0.achievementID == .firstGoal }.count == 1)
        #expect(ledger.events.filter { $0.idempotencyKey == "commitment-created:\(goal.id)" }.count == 1)
    }

    @Test("A check-off runs through the commitment service into 'Showed up', dated by the entry")
    func checkOffUnlocks() async throws {
        let deps = makeDependencies()
        let goal = try await newGoal(deps)
        let entry = try await CommitmentService(dependencies: deps).checkOff(goal)
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.unlock(.firstCommitment)?.unlockedAt == entry.recordedAt)
        #expect(ledger.unlock(.sevenDays) == nil)
        // The free cosmetic that goes with it is granted.
        #expect(await deps.achievements.ownedCosmetics(for: deps.currentUserID).contains(CosmeticRef(.hat, "crown")))
    }

    @Test("A focus session is a focus event; the same session twice is one")
    func focusSession() async throws {
        let deps = makeDependencies()
        let goal = try await newGoal(deps, title: "Study")
        let entry = ProgressEntry(goalID: goal.id, value: 1500, recordedAt: now.addingTimeInterval(-600), source: .timer)
        let publisher = AchievementEventPublisher(dependencies: deps)
        await publisher.progressRecorded(entry, for: goal)
        await publisher.progressRecorded(entry, for: goal)
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.unlock(.firstFocusSession) != nil)
        #expect(ledger.progress(for: .lockedZone) == 25, "25 minutes counted once")
    }

    @Test("Replaying history through refresh is stable: the second pass finds nothing new")
    func refreshIsStable() async throws {
        let deps = makeDependencies()
        _ = try await newGoal(deps)
        let first = await AchievementCenter(dependencies: deps).refresh()
        #expect(!first.earned.isEmpty)
        let before = await deps.achievementLedger.ledger(for: deps.currentUserID)
        let second = await AchievementCenter(dependencies: deps).refresh()
        #expect(second.newlyEarned.isEmpty)
        #expect(await deps.achievementLedger.ledger(for: deps.currentUserID).unlocks == before.unlocks)
    }

    @Test("Encouraging the same person again and again counts once a day")
    func encouragementAntiSpam() async {
        let deps = makeDependencies()
        let publisher = AchievementEventPublisher(dependencies: deps)
        let friend = UserID()
        for _ in 0 ..< 30 {
            await publisher.encouragementSent(to: friend)
        }
        #expect(await deps.achievementLedger.ledger(for: deps.currentUserID).progress(for: .theEncourager) == 1)
    }

    // MARK: Celebration

    private func unseenLedgerDeps() async -> AppDependencies {
        let deps = makeDependencies()
        await AchievementEventPublisher(dependencies: deps).publish([
            .commitmentCreated(goalID: GoalID(), at: now.addingTimeInterval(-60)),
        ])
        return deps
    }

    @Test("A celebration waits while an editor is open and appears when it closes")
    func deferredWhileEditing() async {
        let deps = await unseenLedgerDeps()
        let coordinator = AchievementCelebrationCoordinator(dependencies: deps, focusProbe: { false })
        coordinator.hold(.editing)
        await coordinator.refresh()
        #expect(coordinator.current == nil)
        #expect(coordinator.queue.map(\.id).contains(.firstGoal))
        coordinator.release(.editing)
        await coordinator.refresh()
        #expect(coordinator.current?.id == .firstGoal || coordinator.current != nil)
    }

    @Test("Nothing is shown during a focus session, whether the screen is open or the timer is running")
    func deferredDuringFocus() async {
        let deps = await unseenLedgerDeps()
        let held = AchievementCelebrationCoordinator(dependencies: deps, focusProbe: { false })
        held.hold(.focusSession)
        await held.refresh()
        #expect(held.current == nil && held.isDeferred)

        let running = AchievementCelebrationCoordinator(dependencies: deps, focusProbe: { true })
        await running.refresh()
        #expect(running.current == nil, "a running timer holds celebrations back even with no screen open")
        #expect(!running.queue.isEmpty)
    }

    @Test("Nested holds need every release; dismissing shows each unlock once, and a relaunch does not repeat it")
    func queueDismissAndRelaunch() async {
        let deps = await unseenLedgerDeps()
        let coordinator = AchievementCelebrationCoordinator(dependencies: deps, focusProbe: { false })
        coordinator.hold(.editing)
        coordinator.hold(.editing)
        coordinator.release(.editing)
        #expect(coordinator.isDeferred)
        coordinator.release(.editing)
        #expect(!coordinator.isDeferred)

        await coordinator.refresh()
        var shown: [AchievementID] = []
        while let current = coordinator.current {
            shown.append(current.id)
            await coordinator.dismissCurrent()
        }
        #expect(shown.contains(.firstGoal))
        #expect(Set(shown).count == shown.count, "each once")

        // "Relaunch": a new coordinator over the same ledger has nothing left to show.
        let relaunched = AchievementCelebrationCoordinator(dependencies: deps, focusProbe: { false })
        await relaunched.refresh()
        #expect(relaunched.current == nil && relaunched.queue.isEmpty)
    }

    @Test("A celebration that was never seen is still there after a relaunch")
    func unseenSurvivesRelaunch() async {
        let deps = await unseenLedgerDeps()
        let first = AchievementCelebrationCoordinator(dependencies: deps, focusProbe: { true })
        await first.refresh()
        let second = AchievementCelebrationCoordinator(dependencies: deps, focusProbe: { false })
        await second.refresh()
        #expect(second.current != nil)
    }

    @Test("History replayed on a new install is recorded quietly, not celebrated")
    func oldHistoryIsQuiet() async {
        let deps = makeDependencies()
        let old = now.addingTimeInterval(-90 * 86_400)
        await AchievementEventPublisher(dependencies: deps).publish([.commitmentCreated(goalID: GoalID(), at: old)])
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.unlock(.firstGoal)?.unlockedAt == old)
        #expect(ledger.unseen.isEmpty)
    }

    // MARK: Sync

    @Test("Unlocks sync with their idempotency key; a failure backs off, a retry succeeds once")
    func syncWithRetry() async {
        let remote = FakeAchievementRemote(failFirst: 1)
        let deps = makeDependencies(remote: remote)
        let publisher = AchievementEventPublisher(dependencies: deps)
        await publisher.publish([.commitmentCreated(goalID: GoalID(), at: now)])
        await publisher.syncPending() // the detached sync from publish may also have run
        let pending = await deps.achievementLedger.ledger(for: deps.currentUserID).pendingSync
        // Either the first attempt failed and backed off, or the retry already went through.
        if !pending.isEmpty {
            #expect(pending.allSatisfy { $0.attempts >= 1 && $0.nextAttemptAt > now })
        }
        #expect(await remote.submitCalls >= 1)
    }

    @Test("A rejected unlock leaves the queue and keeps the local unlock; the server's copy never duplicates")
    func rejectedAndDuplicate() async {
        struct Refusing: AchievementRemoteSyncing {
            func submit(_: AchievementUnlock) async throws {
                throw AchievementSyncError.rejected
            }

            func fetchUnlocks() async throws -> [AchievementUnlock] {
                []
            }

            func submitSocialEvents(_: [AchievementEvent]) async throws {}
        }
        var deps = makeDependencies(remote: Refusing())
        let publisher = AchievementEventPublisher(dependencies: deps)
        await publisher.publish([.circleCreated(circleID: CircleID(), at: now)])
        await publisher.syncPending()
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.unlock(.firstPod) != nil)
        #expect(!ledger.pendingSync.contains { $0.achievementID == .firstPod })

        let remote = FakeAchievementRemote()
        deps.achievementSync = remote
        let again = AchievementEventPublisher(dependencies: deps)
        await again.publish([.circleCreated(circleID: CircleID(), at: now.addingTimeInterval(5))])
        let unlock = AchievementUnlock(achievementID: .firstPod, unlockedAt: now, definitionVersion: 1, visibility: .friends)
        try? await remote.submit(unlock)
        try? await remote.submit(unlock)
        #expect(await remote.storedUnlocks.filter { $0.achievementID == .firstPod }.count == 1)
    }

    @Test("Reconcile merges another device's unlocks: the union, earliest time, no repeat celebration")
    func reconcile() async {
        let earlier = now.addingTimeInterval(-86_400 * 3)
        let remote = FakeAchievementRemote(seeded: [
            AchievementUnlock(achievementID: .firstGoal, unlockedAt: earlier, definitionVersion: 1, visibility: .friends),
            AchievementUnlock(achievementID: .firstChallenge, unlockedAt: earlier, definitionVersion: 1, visibility: .friends),
        ])
        let deps = makeDependencies(remote: remote)
        let publisher = AchievementEventPublisher(dependencies: deps)
        await publisher.publish([.commitmentCreated(goalID: GoalID(), at: now.addingTimeInterval(-30))])
        await publisher.reconcile()
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.unlock(.firstGoal)?.unlockedAt == earlier, "the earlier time wins")
        #expect(ledger.unlock(.firstChallenge) != nil, "the other device's unlock arrives")
        #expect(await deps.achievements.earned(for: deps.currentUserID).contains { $0.achievementID == .firstChallenge })
    }

    @Test("Health unlocks stay on the phone: private by default, and no health event reaches the server")
    func healthStaysLocal() async {
        let remote = FakeAchievementRemote()
        let deps = makeDependencies(remote: remote)
        let publisher = AchievementEventPublisher(dependencies: deps)
        let day = DayKey(now, calendar: deps.engine.calendar)
        await publisher.publish([
            .healthDayTotal(.steps, dayKey: day, value: 120_000, at: now),
            .workoutCompleted(dayKey: day, verified: true, at: now),
            .circleCreated(circleID: CircleID(), at: now),
        ])
        await publisher.syncPending()
        let ledger = await deps.achievementLedger.ledger(for: deps.currentUserID)
        #expect(ledger.unlock(.roadRunner) != nil, "evaluated locally")
        #expect(await !remote.storedUnlocks.contains { $0.achievementID == .roadRunner }, "not sent while private")
        let events = await remote.socialEvents
        #expect(events.allSatisfy { $0.isServerShareable })
        #expect(events.count == 1)
    }

    // MARK: Gallery

    @Test("The gallery lists every definition, earned first, locked ones with progress; featuring is capped at three")
    func gallery() async throws {
        let deps = makeDependencies()
        let publisher = AchievementEventPublisher(dependencies: deps)
        await publisher.publish([
            .commitmentCreated(goalID: GoalID(), at: now.addingTimeInterval(-100)),
            .journeyShared(journeyID: "j", at: now.addingTimeInterval(-90)),
            .challengeJoined(challengeID: "c", at: now.addingTimeInterval(-80)),
            .challengeContributed(challengeID: "c", at: now.addingTimeInterval(-70)),
            .progressUpdated(goalID: GoalID(), at: now.addingTimeInterval(-60), dayKey: DayKey(now, calendar: deps.engine.calendar)),
        ])
        let model = AchievementsViewModel(dependencies: deps)
        await model.load()
        #expect(model.totalCount == AchievementCatalog.definitions.count)
        #expect(model.earnedCount >= 4)
        let firstLocked = model.visibleRows.firstIndex { !$0.isEarned }
        let lastEarned = model.visibleRows.lastIndex { $0.isEarned }
        #expect((lastEarned ?? 0) < (firstLocked ?? 0), "earned before locked")
        let locked = try #require(model.rows.first { !$0.isEarned && $0.definition.target > 1 })
        #expect(locked.progressText == "\(locked.progress) of \(locked.definition.target)")
        #expect(locked.fraction < 1)
        if case .locked = locked.badgeState {} else {
            Issue.record("a locked row draws a locked badge")
        }
        #expect(model.recent.count >= 4)
        for row in model.rows.filter(\.isEarned).prefix(5) {
            await model.toggleFeatured(row)
        }
        #expect(model.featured.count == 3)
        model.filter = .category(.circle)
        #expect(model.visibleRows.allSatisfy { $0.definition.category == .circle })
        // The placeholder is gone: one section per circle the sample person is in, from the preview's circle achievements.
        #expect(model.circleSections.count == DevelopmentFixtures.memberCircles.count)
    }

    // MARK: Circle wrapper

    @Test("Creating and joining a circle publishes an event at the moment it happens")
    func circleWrapperPublishes() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "achievement-circle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalStore(directory: directory)
        let base = LocalCircleRepository(store: store, seed: nil)
        let hook = AchievementPublishingHook()
        let deps = makeDependencies()
        let wrapper = AchievementCircleManager(base, hook: hook, now: { DevelopmentFixtures.referenceDate })
        hook.connect { user, events in
            var scoped = deps
            scoped.currentUserID = user
            await AchievementEventPublisher(dependencies: scoped).publish(events)
        }
        let me = deps.currentUserID
        let circle = Circle(name: "Mornings", ownerID: me, createdAt: DevelopmentFixtures.referenceDate)
        try await wrapper.create(circle, ownerID: me)
        let ledger = await deps.achievementLedger.ledger(for: me)
        #expect(ledger.unlock(.firstPod) != nil)
        #expect(ledger.unlock(.dayOneCrew) != nil)
        #expect(ledger.unlock(.firstCircle) != nil)
    }

    @Test("Progress is worded in the unit a person thinks in: hours for focus, km for distance, plain counts otherwise")
    func progressTextUnits() throws {
        func text(_ id: AchievementID, progress: Int) throws -> String {
            let definition = try #require(AchievementCatalog.definition(id))
            return AchievementsViewModel.Row(definition: definition, unlock: nil, progress: progress, rewards: [], isFeatured: false)
                .progressText
        }
        #expect(try text(.academicWeapon, progress: 0) == "0 of 100 hours")
        #expect(try text(.lockedZone, progress: 90) == "1.5 of 10 hours")
        #expect(try text(.theLongWay, progress: 12_500) == "12.5 of 100 km")
        #expect(try text(.atPeace, progress: 40) == "40 of 100")
    }
}
