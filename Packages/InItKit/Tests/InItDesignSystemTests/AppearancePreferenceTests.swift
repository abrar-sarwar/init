import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

struct AppearancePreferenceTests {
    @Test func darkIsTheDefaultWhenNothingIsStored() throws {
        let defaults = try #require(UserDefaults(suiteName: "appearance-test-empty"))
        defaults.removePersistentDomain(forName: "appearance-test-empty")
        #expect(AppearancePreference.stored(in: defaults) == .dark)
        #expect(AppearancePreference.default.colorScheme == .dark)
    }

    @Test func aStoredChoiceIsKeptAndGarbageFallsBackToDark() throws {
        let defaults = try #require(UserDefaults(suiteName: "appearance-test-choice"))
        defaults.removePersistentDomain(forName: "appearance-test-choice")
        defaults.set("light", forKey: AppearancePreference.storageKey)
        #expect(AppearancePreference.stored(in: defaults) == .light)
        #expect(AppearancePreference.light.colorScheme == .light)
        defaults.set("neon", forKey: AppearancePreference.storageKey)
        #expect(AppearancePreference.stored(in: defaults) == .dark)
        #expect(AppearancePreference.system.colorScheme == nil)
    }
}
