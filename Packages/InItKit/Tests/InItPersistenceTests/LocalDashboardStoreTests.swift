import Foundation
import InItCore
import InItPersistence
import Testing

@Suite("Today layouts on the device")
struct LocalDashboardStoreTests {
    private let alice = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000D1")!)
    private let bao = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000D2")!)

    @Test("One account's entry that can't be read is dropped; every other account's layout is kept, also after a save")
    func oneBadEntryKeepsTheOthers() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("init-dash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let good = DashboardConfiguration(
            modules: [DashboardModule(.water)], isCustomized: true, hiddenSections: [.recentActivity]
        )
        let encoded = try String(decoding: JSONEncoder().encode(good), as: UTF8.self)
        // Alice's entry is not an arrangement at all (a damaged file, or a shape no version wrote).
        let file = #"{"\#(alice.description)": 7, "\#(bao.description)": \#(encoded)}"#
        try Data(file.utf8).write(to: directory.appendingPathComponent("dashboards.json"))

        let store = LocalDashboardStore(store: LocalStore(directory: directory))
        #expect(await store.configuration(for: alice) == nil)
        #expect(await store.configuration(for: bao) == good)
        // Saving for one account writes the file again: the readable one survives it.
        await store.save(DashboardConfiguration(hiddenSections: [.weeklyRecap]), for: alice)
        let reopened = LocalDashboardStore(store: LocalStore(directory: directory))
        #expect(await reopened.configuration(for: bao) == good)
        #expect(await reopened.configuration(for: alice)?.hiddenSections == [.weeklyRecap])
    }
}
