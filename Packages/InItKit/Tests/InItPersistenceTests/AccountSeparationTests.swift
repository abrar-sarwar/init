import Foundation
import InItCore
import InItPersistence
import Testing

@Suite("Two accounts on one phone")
struct AccountSeparationTests {
    private let ana = UserID()
    private let ben = UserID()
    private let now = Date(timeIntervalSince1970: 1_796_288_400)

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "accounts-\(UUID().uuidString)")
    }

    private func gym(_ name: String) -> GymLocation {
        GymLocation(name: name, latitude: 51.5, longitude: -0.1)
    }

    @Test("A second account does not inherit the first one's insight opt-ins, gyms or visits")
    func trackingIsPerAccount() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tracking = LocalTrackingStore(store: LocalStore(directory: directory))
        await tracking.bindAccount(ana)
        await tracking.setSource(.insightRestingHeartRate, enabled: true)
        var settings = await tracking.gymSettings()
        let place = gym("Ana's gym")
        settings.locations = [place]
        await tracking.saveGymSettings(settings)
        await tracking.recordArrival(locationID: place.id, at: now)

        await tracking.bindAccount(ben)
        #expect(await tracking.isSourceEnabled(.insightRestingHeartRate) == false, "opt-in insights stay off for a new account")
        #expect(await tracking.gymSettings().locations.isEmpty)
        #expect(await tracking.visits().isEmpty)
        await tracking.setSource(.insightHeartRateVariability, enabled: true)

        await tracking.bindAccount(ana)
        #expect(await tracking.isSourceEnabled(.insightRestingHeartRate))
        #expect(await tracking.isSourceEnabled(.insightHeartRateVariability) == false)
        #expect(await tracking.gymSettings().locations.map(\.name) == ["Ana's gym"])
        #expect(await tracking.visits().count == 1)

        // And after a relaunch.
        let again = LocalTrackingStore(store: LocalStore(directory: directory))
        await again.bindAccount(ben)
        #expect(await again.isSourceEnabled(.insightHeartRateVariability))
        #expect(await again.gymSettings().locations.isEmpty)
    }

    @Test("Unkeyed data from before accounts were kept apart goes to the first account that signs in, once")
    func legacyMigration() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let raw = LocalStore(directory: directory)
        var legacy = TrackingStoreData()
        legacy.sourceSwitches[TrackingSourceID.insightCardioFitness.rawValue] = true
        legacy.gym.locations = [gym("Old gym")]
        await raw.save(legacy, key: "tracking")

        let tracking = LocalTrackingStore(store: raw)
        await tracking.bindAccount(ana)
        #expect(await tracking.isSourceEnabled(.insightCardioFitness))
        #expect(await tracking.gymSettings().locations.map(\.name) == ["Old gym"])
        await tracking.bindAccount(ben)
        #expect(await tracking.isSourceEnabled(.insightCardioFitness) == false)
        #expect(await tracking.gymSettings().locations.isEmpty, "only the first account inherits it")

        let relaunched = LocalTrackingStore(store: LocalStore(directory: directory))
        await relaunched.bindAccount(ana)
        #expect(await relaunched.gymSettings().locations.map(\.name) == ["Old gym"])
    }

    @Test("Wiping one account's tracking data leaves the other's")
    func wipeTracking() async {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tracking = LocalTrackingStore(store: LocalStore(directory: directory))
        await tracking.bindAccount(ana)
        await tracking.setSource(.insightRestingHeartRate, enabled: true)
        await tracking.bindAccount(ben)
        await tracking.setSource(.insightRestingHeartRate, enabled: true)
        await tracking.wipeLocalData(for: ana)
        await tracking.bindAccount(ana)
        #expect(await tracking.isSourceEnabled(.insightRestingHeartRate) == false)
        await tracking.bindAccount(ben)
        #expect(await tracking.isSourceEnabled(.insightRestingHeartRate))
    }

    @Test("Deleting an account clears its stores and no one else's; signing out clears only Health and location data")
    func wipers() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let raw = LocalStore(directory: directory)
        let goals = LocalGoalRepository(store: raw)
        let ledgers = LocalAchievementLedgerStore(store: raw)
        let nutrition = LocalNutritionRepository(store: raw)
        let health = LocalHealthRecordsRepository(store: raw)
        let wrapped = LocalWrappedPreferencesStore(store: raw)
        let rewards = LocalRewardInventoryStore(store: raw)
        let wipers = LocalDataWipers(
            health: [nutrition, health, GoalHealthEntryWiper(goals: goals)],
            account: [ledgers, wrapped, rewards, goals]
        )

        func goal(_ owner: UserID) -> Goal {
            Goal(
                ownerID: owner, title: "Steps", category: .fitness,
                target: GoalTarget(metric: .count(unitLabel: "steps"), value: 100, cadence: .daily), createdAt: now
            )
        }
        let anaGoal = goal(ana), benGoal = goal(ben)
        try await goals.save(anaGoal)
        try await goals.save(benGoal)
        try await goals.record(ProgressEntry(goalID: anaGoal.id, value: 900, recordedAt: now, source: .healthKit))
        try await goals.record(ProgressEntry(goalID: anaGoal.id, value: 3, recordedAt: now, source: .manual))
        try await goals.record(ProgressEntry(goalID: benGoal.id, value: 900, recordedAt: now, source: .healthKit))
        for user in [ana, ben] {
            await ledgers.update(for: user) { $0.apply(
                [.commitmentCreated(goalID: GoalID(), at: now)], definitions: AchievementCatalog.definitions, now: now
            ) }
            await wrapped.save(.standard, for: user)
            _ = try? await nutrition.save(
                NutritionEntry(ownerID: user, name: "Lunch", meal: .lunch, energyKilocalories: 500, consumedAt: now, createdAt: now)
            )
        }

        await wipers.wipeAfterSignOut(for: ana)
        #expect(try await goals.entries(for: anaGoal.id).map(\.source) == [.manual], "Health readings go, hand-made check-ins stay")
        #expect(try await goals.entries(for: benGoal.id).count == 1)
        #expect(await nutrition.entries(for: ana, in: DateInterval(start: now.addingTimeInterval(-3600), duration: 7200)).isEmpty)
        #expect(await nutrition.entries(for: ben, in: DateInterval(start: now.addingTimeInterval(-3600), duration: 7200)).count == 1)
        #expect(await ledgers.ledger(for: ana).unlocks.isEmpty == false, "sign-out keeps the account's achievements")

        await wipers.wipeAfterDeletion(for: ana)
        #expect(try await goals.goals(ownedBy: ana).isEmpty)
        #expect(try await goals.goals(ownedBy: ben).count == 1)
        #expect(await ledgers.ledger(for: ana).unlocks.isEmpty)
        #expect(await ledgers.ledger(for: ben).unlocks.isEmpty == false)
        #expect(await wrapped.preferences(for: ben) == .standard)

        // The files agree after a relaunch.
        let again = LocalGoalRepository(store: LocalStore(directory: directory))
        #expect(try await again.goals(ownedBy: ana).isEmpty)
        #expect(try await again.entries(for: benGoal.id).count == 1)
    }
}
