import Foundation
import Testing
@testable import InItSupabase

@Suite("Presence device identifier")
struct PresenceDeviceTests {
    @Test("The installation keeps one identifier the server accepts")
    func stableAndValid() {
        let first = PresenceDevice.identifier
        #expect(PresenceDevice.identifier == first, "the same installation reports as the same device")
        #expect(PresenceDevice.isValid(first))
        #expect(!PresenceDevice.isValid("x"))
        #expect(!PresenceDevice.isValid("phone 1111"), "spaces are refused, as the server refuses them")
        #expect(!PresenceDevice.isValid(String(repeating: "a", count: 65)))
    }
}
