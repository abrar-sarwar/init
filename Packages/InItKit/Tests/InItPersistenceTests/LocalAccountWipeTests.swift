import Foundation
import InItCore
import Testing
@testable import InItPersistence

@Suite("Wiping one account on a device that holds two")
struct LocalAccountWipeTests {
    private let alice = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000E1")!)
    private let bao = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000E2")!)

    private func store() -> LocalStore {
        LocalStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("init-acct-\(UUID().uuidString)"))
    }

    @Test("Local profiles: only the deleted account's profile goes, and it does not come back from memory")
    func profiles() async throws {
        let store = store()
        let repo = LocalProfileRepository(store: store)
        try await repo.update(UserProfile(id: alice, handle: "alice", displayName: "Alice"))
        try await repo.update(UserProfile(id: bao, handle: "bao", displayName: "Bao"))
        await repo.wipeLocalData(for: alice)
        await #expect(throws: RepositoryError.notFound) { try await repo.profile(for: alice) }
        #expect(try await repo.profile(for: bao).displayName == "Bao")
        // A fresh repository over the same files sees the same.
        let reopened = LocalProfileRepository(store: store)
        await #expect(throws: RepositoryError.notFound) { try await reopened.profile(for: alice) }
        #expect(try await reopened.profile(for: bao).handle == "bao")
    }

    @Test("Media files are removed for the deleted account only")
    func media() async throws {
        let store = store()
        let repo = LocalMediaRepository(store: store)
        // Files are named with the first eight characters of the id, so use ids that differ there.
        let first = try UserID(#require(UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000001")))
        let second = try UserID(#require(UUID(uuidString: "BBBBBBBB-0000-4000-8000-000000000002")))
        let mine = try await repo.store(Data([1, 2, 3]), kind: .avatar, fileExtension: "jpg", ownerID: first)
        let theirs = try await repo.store(Data([4, 5, 6]), kind: .avatar, fileExtension: "jpg", ownerID: second)
        await repo.wipeLocalData(for: first)
        #expect(!FileManager.default.fileExists(atPath: mine.path))
        #expect(FileManager.default.fileExists(atPath: theirs.path))
    }

    @Test("Keyed files and prefixed files: the wiper removes the account's and nobody else's")
    func keyWiper() async {
        let store = store()
        await store.save(["x"], key: "profile-cosmetics-\(alice.description)")
        await store.save(["y"], key: "profile-cosmetics-\(bao.description)")
        await store.save(["a"], key: "inbox-\(alice.description)-c1")
        await store.save(["b"], key: "inbox-\(alice.description)-c2")
        await store.save(["c"], key: "inbox-\(bao.description)-c1")
        let wiper = LocalStoreKeyWiper(
            store: store,
            keys: { ["profile-cosmetics-\($0.description)"] },
            prefixes: { ["inbox-\($0.description)-"] }
        )
        await wiper.wipeLocalData(for: alice)
        #expect(await store.load([String].self, key: "profile-cosmetics-\(alice.description)") == nil)
        #expect(await store.load([String].self, key: "inbox-\(alice.description)-c1") == nil)
        #expect(await store.load([String].self, key: "inbox-\(alice.description)-c2") == nil)
        #expect(await store.load([String].self, key: "profile-cosmetics-\(bao.description)") == ["y"])
        #expect(await store.load([String].self, key: "inbox-\(bao.description)-c1") == ["c"])
    }

    @Test("The circle caches keep a second account's rows when the first is wiped")
    func circleCaches() async {
        let store = store()
        let celebrations = LocalCircleCelebrationStore(store: store)
        await celebrations.markSeen(["a"], viewer: alice)
        await celebrations.markSeen(["b"], viewer: bao)
        await celebrations.wipeLocalData(for: alice)
        #expect(await celebrations.seenKeys(viewer: alice).isEmpty)
        #expect(await celebrations.seenKeys(viewer: bao) == ["b"])
    }

    @Test("The deletion mark survives a relaunch and clears per account")
    func marker() async throws {
        let defaults = try #require(UserDefaults(suiteName: "init-wipe-tests-\(UUID().uuidString)"))
        let marker = UserDefaultsAccountDeletionMarker(defaults: defaults)
        await marker.markPending(alice)
        await marker.markPending(alice)
        await marker.markPending(bao)
        let reopened = UserDefaultsAccountDeletionMarker(defaults: defaults)
        #expect(await Set(reopened.pending()) == [alice, bao])
        await reopened.clear(alice)
        #expect(await reopened.pending() == [bao])
        await reopened.clear(bao)
        #expect(await reopened.pending().isEmpty)
    }
}
