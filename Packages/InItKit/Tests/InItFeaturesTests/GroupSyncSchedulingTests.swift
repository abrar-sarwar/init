import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

/// A group sync that never answers, like a server that hangs. Cancelling it ends it.
private actor HangingSyncer: GroupContributionSyncing {
    private(set) var started = 0
    private(set) var cancelled = false

    func linkedSources() async -> Set<TrackingSourceID> {
        []
    }

    func sync(
        sourceState: @escaping @Sendable (TrackingSourceID) async -> GroupContributionSourceState,
        ignoringBackoff: Bool,
        recentWindow: TimeInterval
    ) async -> GroupContributionSyncReport {
        started += 1
        do {
            try await Task.sleep(for: .seconds(3600))
        } catch {
            cancelled = true
        }
        return GroupContributionSyncReport()
    }
}

private actor NullOutbox: GroupContributionOutboxStoring {
    func outbox(for user: UserID) async -> GroupContributionOutbox {
        GroupContributionOutbox()
    }

    func update(for user: UserID, _ change: @Sendable (inout GroupContributionOutbox) -> Void) async {}
}

@MainActor
@Suite("Group sync never holds Today back")
struct GroupSyncSchedulingTests {
    @Test("Today's load returns while the group sync hangs; the sync runs in the background and is cancellable")
    func todayDoesNotWait() async throws {
        let hanging = HangingSyncer()
        var deps = AppDependencies.preview
        deps.tracking.groupContributions = hanging
        let model = TodayViewModel(dependencies: deps)
        await model.load()
        #expect(model.state.value != nil, "the load finished although the group sync never answers")
        var waited = 0
        while await hanging.started == 0, waited < 100 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        #expect(await hanging.started == 1, "the sync was started after first paint")
        // A second load does not pile up a second sync while one is still running.
        await model.load()
        #expect(await hanging.started == 1)
        model.cancelGroupSync()
        waited = 0
        while await !hanging.cancelled, waited < 100 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        #expect(await hanging.cancelled)
    }

    @Test("The coordinator's own sync can skip the group send, so it never waits on it either")
    func syncCanSkipGroupSend() async {
        let hanging = HangingSyncer()
        var deps = AppDependencies.preview
        deps.tracking.groupContributions = hanging
        _ = await TrackingCoordinator(dependencies: deps).sync(skipIfSyncedWithin: 120, sendingGroupDays: false)
        #expect(await hanging.started == 0)
    }

    @Test("One service per signed-in user: the same instance for the same user, a new one when the user changes")
    func sharedPerUser() {
        let holder = GroupSyncerHolder()
        var built = 0
        let alice = UserID()
        let bao = UserID()
        func make() -> any GroupContributionSyncing {
            built += 1
            return HangingSyncer()
        }
        let first = holder.service(for: alice, make: make)
        let second = holder.service(for: alice, make: make)
        #expect(built == 1 && (first as AnyObject) === (second as AnyObject))
        let other = holder.service(for: bao, make: make)
        #expect(built == 2 && (other as AnyObject) !== (first as AnyObject))
        // Back to the first user: never the instance that was built for the other account.
        let again = holder.service(for: alice, make: make)
        #expect(built == 3 && (again as AnyObject) !== (other as AnyObject))
    }

    @Test("Through the coordinator the service (and so its cache) is shared across calls and rebuilt on user change")
    func coordinatorSharesTheService() {
        var deps = AppDependencies.preview
        deps.tracking = TrackingServices(groupContributionOutbox: NullOutbox())
        let services = deps.tracking
        let alice = deps.currentUserID
        let a = services.groupSyncerHolder.service(for: alice) { Self.fake() }
        _ = TrackingCoordinator(dependencies: deps)
        let b = services.groupSyncerHolder.service(for: alice) { Self.fake() }
        #expect((a as AnyObject) === (b as AnyObject))
        deps.currentUserID = UserID()
        let c = services.groupSyncerHolder.service(for: deps.currentUserID) { Self.fake() }
        #expect((a as AnyObject) !== (c as AnyObject))
    }

    private static func fake() -> any GroupContributionSyncing {
        HangingSyncer()
    }
}
