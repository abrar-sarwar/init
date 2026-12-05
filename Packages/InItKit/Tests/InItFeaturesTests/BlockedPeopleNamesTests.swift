import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

/// A profile store that, like the server after a block, can no longer read a blocked person's profile.
private actor HidingProfiles: ProfileRepository {
    let inner: any ProfileRepository
    let hidden: Set<UserID>
    init(_ inner: any ProfileRepository, hiding hidden: Set<UserID>) {
        self.inner = inner
        self.hidden = hidden
    }

    func profile(for userID: UserID) async throws -> UserProfile {
        guard !hidden.contains(userID) else { throw RepositoryError.notFound }
        return try await inner.profile(for: userID)
    }

    func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
        try await inner.profiles(for: userIDs.filter { !hidden.contains($0) })
    }

    func update(_ profile: UserProfile) async throws {
        try await inner.update(profile)
    }

    func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
        try await inner.isHandleAvailable(handle, excluding: userID)
    }
}

@MainActor
@Suite("Blocked people keep their names")
struct BlockedPeopleNamesTests {
    private let me = UserID()
    private let bao = UserID()
    private let cy = UserID()

    private func profiles() -> InMemoryProfileRepository {
        InMemoryProfileRepository(profiles: [
            UserProfile(id: me, handle: "ana", displayName: "Ana"),
            UserProfile(id: bao, handle: "bao", displayName: "Bao Tran"),
            UserProfile(id: cy, handle: "cy", displayName: "Cy"),
        ])
    }

    @Test("The in-memory list names only the people this person blocked, with when, and forgets an unblock")
    func fixture() async {
        let blocks = InMemoryBlockRepository(profiles: profiles())
        await blocks.setBlocked(true, user: bao, by: me)
        await blocks.setBlocked(true, user: me, by: cy)
        let mine = await blocks.blockedPeople(by: me)
        #expect(mine.map(\.id) == [bao])
        #expect(mine.first?.displayName == "Bao Tran" && mine.first?.handle == "bao")
        #expect(mine.first?.blockedAt != nil)
        #expect(await blocks.blockedPeople(by: bao).isEmpty, "the blocked person never sees the block")
        await blocks.setBlocked(false, user: bao, by: me)
        #expect(await blocks.blockedPeople(by: me).isEmpty)
    }

    @Test("With sync, names come from the block list although the profile can no longer be read")
    func namesWhenProfilesAreHidden() async throws {
        var deps = AppDependencies.preview
        deps.currentUserID = me
        let all = profiles()
        // The block list knows names (the server's my_blocked_people); the app's profile store hides blocked people.
        deps.blocks = InMemoryBlockRepository(profiles: all)
        deps.profiles = HidingProfiles(all, hiding: [bao, cy])
        await deps.blocks.setBlocked(true, user: bao, by: me)
        await deps.blocks.setBlocked(true, user: me, by: cy)

        let model = BlockedPeopleViewModel(dependencies: deps)
        await model.load()
        #expect(model.people.count == 1, "someone who blocked you is never listed")
        let person = try #require(model.people.first)
        #expect(person.id == bao && person.name == "Bao Tran" && person.handle == "bao")
        #expect(person.initials == "BT")

        await model.unblock(bao)
        #expect(model.people.isEmpty, "unblocking removes the row")
    }

    @Test("A row with no name and no readable profile falls back to a neutral label")
    func fallback() async {
        var deps = AppDependencies.preview
        deps.currentUserID = me
        deps.blocks = InMemoryBlockRepository()
        deps.profiles = HidingProfiles(profiles(), hiding: [bao])
        await deps.blocks.setBlocked(true, user: bao, by: me)
        await deps.blocks.setBlocked(true, user: cy, by: me)
        let model = BlockedPeopleViewModel(dependencies: deps)
        await model.load()
        let names = Dictionary(uniqueKeysWithValues: model.people.map { ($0.id, $0.name) })
        #expect(names[bao] == "Someone you blocked")
        #expect(names[cy] == "Cy", "a profile the app can still read names the row (a device without sync)")
    }
}
