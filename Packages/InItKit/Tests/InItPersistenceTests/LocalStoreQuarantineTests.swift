import Foundation
import InItCore
import InItPersistence
import Testing

/// A file the app can't decode must never be erased by the next save (friends-beta data-loss audit, gap 2).
@Suite("Unreadable local files are kept aside, never overwritten")
struct LocalStoreQuarantineTests {
    private let owner = UserID()
    private let now = Date(timeIntervalSince1970: 1_796_288_400)

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "store-quarantine-\(UUID().uuidString)")
    }

    @Test("an undecodable file is moved aside with its bytes intact")
    func quarantines() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LocalStore(directory: dir)
        let garbage = Data("{\"goals\": [ {\"not\": \"a goal\"} ], \"entries\": 7}".utf8)
        try garbage.write(to: dir.appending(path: "goals.json"))

        #expect(await store.load([Goal].self, key: "goals") == nil)
        let aside = await store.quarantined(key: "goals")
        #expect(aside.count == 1)
        #expect(try Data(contentsOf: aside[0]) == garbage)
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "goals.json").path))
    }

    @Test("a goal saved after an unreadable load leaves the old file recoverable")
    func repositoryDoesNotEraseUnreadableGoals() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LocalStore(directory: dir)
        let original = Data("not json at all".utf8)
        try original.write(to: dir.appending(path: "goals.json"))

        let repository = LocalGoalRepository(store: store)
        let goal = Goal(
            ownerID: owner, title: "Read", category: .education,
            target: GoalTarget(metric: .count(unitLabel: "pages"), value: 10, cadence: .daily), createdAt: now
        )
        try await repository.save(goal)

        let aside = await store.quarantined(key: "goals")
        #expect(aside.count == 1)
        #expect(try Data(contentsOf: aside[0]) == original)
    }

    @Test("a readable file loads normally and nothing is set aside")
    func readable() async {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LocalStore(directory: dir)
        await store.save(["a", "b"], key: "list")
        #expect(await store.load([String].self, key: "list") == ["a", "b"])
        #expect(await store.quarantined(key: "list").isEmpty)
    }
}
