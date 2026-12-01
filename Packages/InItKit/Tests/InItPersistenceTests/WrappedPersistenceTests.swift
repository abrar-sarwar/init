import Foundation
import InItCore
import InItPersistence
import Testing

@Suite("Wrapped preferences persistence")
struct WrappedPersistenceTests {
    @Test("Preferences are per account and survive a relaunch; a new account starts from the safe defaults")
    func relaunch() async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wrapped-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let me = UserID(), other = UserID()
        let first = LocalWrappedPreferencesStore(store: LocalStore(directory: folder))
        #expect(await first.preferences(for: me) == .standard)
        var changed = WrappedPreferences.standard
        changed.weeklyReadyNotification = true
        changed.includesCommitmentNames = true
        changed.enabledCategories.remove(.circles)
        changed.lastPeriodKind = .year
        await first.save(changed, for: me)

        // A new store over the same folder is the app after a relaunch.
        let second = LocalWrappedPreferencesStore(store: LocalStore(directory: folder))
        #expect(await second.preferences(for: me) == changed)
        #expect(await second.preferences(for: other) == .standard)
        #expect(await second.preferences(for: other).weeklyReadyNotification == false)
    }
}
