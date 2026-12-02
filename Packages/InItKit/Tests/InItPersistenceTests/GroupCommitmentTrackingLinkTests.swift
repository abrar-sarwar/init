import Foundation
import InItCore
import InItFixtures
import InItPersistence
import Testing

@Suite("Group commitment tracking links stay on the device, per account")
struct GroupCommitmentTrackingLinkTests {
    private let ana = UserID()
    private let ben = UserID()
    private let commitment = GroupCommitmentID()
    private let other = GroupCommitmentID()

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "tracking-links-\(UUID().uuidString)")
    }

    @Test("Links are per account and per commitment, and nil means by hand")
    func perAccount() async {
        let store = InMemoryGroupCommitmentTrackingLinks()
        await store.setLink(.init(commitmentID: commitment, userID: ana, source: .healthSteps))
        await store.setLink(.init(commitmentID: commitment, userID: ben, source: nil))
        await store.setLink(.init(commitmentID: other, userID: ana, source: .focusTimer))
        let anas = await store.link(for: commitment, user: ana)
        let bens = await store.link(for: commitment, user: ben)
        #expect(anas?.source == .healthSteps)
        #expect(bens != nil && bens?.source == nil, "a link to nothing is a choice: by hand")
        #expect(await store.link(for: other, user: ben) == nil, "no choice made yet")
        #expect(await store.links(for: ana).count == 2)
        await store.removeLink(commitmentID: commitment, user: ana)
        let removedAna = await store.link(for: commitment, user: ana)
        let keptBen = await store.link(for: commitment, user: ben)
        #expect(removedAna == nil && keptBen != nil)
    }

    @Test("The local store survives a relaunch, is kept out of backups and never mixes accounts")
    func persistence() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = LocalGroupCommitmentTrackingLinks(store: LocalStore(directory: directory))
        await first.setLink(.init(commitmentID: commitment, userID: ana, source: .healthSteps))
        await first.setLink(.init(commitmentID: commitment, userID: ben, source: nil))

        let file = directory.appending(path: "group-commitment-tracking-links.json")
        #expect(try (file.resourceValues(forKeys: [.isExcludedFromBackupKey])).isExcludedFromBackup == true)

        let relaunched = LocalGroupCommitmentTrackingLinks(store: LocalStore(directory: directory))
        #expect(await relaunched.link(for: commitment, user: ana)?.source == .healthSteps)
        #expect(await relaunched.links(for: ben).map(\.source) == [nil])
        #expect(await relaunched.links(for: UserID()).isEmpty)
    }

    @Test("The data wipe removes one account's links and leaves everyone else's")
    func wipe() async {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalGroupCommitmentTrackingLinks(store: LocalStore(directory: directory))
        await store.setLink(.init(commitmentID: commitment, userID: ana, source: .healthSteps))
        await store.setLink(.init(commitmentID: other, userID: ana, source: nil))
        await store.setLink(.init(commitmentID: commitment, userID: ben, source: .healthSteps))

        let wipers = LocalDataWipers(health: [store])
        await wipers.wipeAfterSignOut(for: ana)
        #expect(await store.links(for: ana).isEmpty)
        #expect(await store.links(for: ben).count == 1)
        let relaunched = LocalGroupCommitmentTrackingLinks(store: LocalStore(directory: directory))
        let anaLinks = await relaunched.links(for: ana)
        let benLinks = await relaunched.links(for: ben)
        #expect(anaLinks.isEmpty && benLinks.count == 1)
    }
}
