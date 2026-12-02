import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

/// Counts how often the group days were sent, answering at once.
private actor CountingSyncer: GroupContributionSyncing {
    private(set) var syncs = 0

    func linkedSources() async -> Set<TrackingSourceID> {
        []
    }

    func sync(
        sourceState: @escaping @Sendable (TrackingSourceID) async -> GroupContributionSourceState,
        ignoringBackoff: Bool,
        recentWindow: TimeInterval
    ) async -> GroupContributionSyncReport {
        syncs += 1
        return GroupContributionSyncReport()
    }
}

@MainActor
@Suite("Choosing automatic counting sends the first days now")
struct GroupSyncAfterChoiceTests {
    private func waitForSync(_ syncer: CountingSyncer) async throws -> Int {
        var waited = 0
        while await syncer.syncs == 0, waited < 150 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        return await syncer.syncs
    }

    @Test("Accepting an invitation with automatic counting triggers a group sync without a new app open")
    func acceptTriggersSync() async throws {
        let syncer = CountingSyncer()
        var deps = AppDependencies.preview
        deps.tracking.groupContributions = syncer
        let model = GroupCommitmentsTodayViewModel(dependencies: deps, timeZoneID: "UTC")
        await model.load()
        await model.accept(model.invitations[0], shareAmount: false, rankMe: false, countAutomatically: true)
        #expect(try await waitForSync(syncer) >= 1)
    }

    @Test("Accepting by hand sends nothing: there is nothing to count automatically")
    func acceptByHandDoesNotSync() async throws {
        let syncer = CountingSyncer()
        var deps = AppDependencies.preview
        deps.tracking.groupContributions = syncer
        let model = GroupCommitmentsTodayViewModel(dependencies: deps, timeZoneID: "UTC")
        await model.load()
        await model.accept(model.invitations[0], shareAmount: false, rankMe: false, countAutomatically: false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await syncer.syncs == 0)
    }

    @Test("Joining from the commitment screen with automatic counting triggers a group sync")
    func joinTriggersSync() async throws {
        let syncer = CountingSyncer()
        var deps = AppDependencies.preview
        deps.tracking.groupContributions = syncer
        let model = GroupCommitmentViewModel(
            commitmentID: DevelopmentFixtures.focusInvitationID, dependencies: deps, timeZoneID: "UTC"
        )
        await model.load()
        await model.join(sharing: .completionOnly, competitiveConsent: false, automaticSource: .focusTimer)
        #expect(try await waitForSync(syncer) >= 1)
    }
}
