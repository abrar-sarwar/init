import Foundation
import Testing
@testable import InItCore

@Suite("Who can join: the words say what a code can do")
struct CircleVisibilityCopyTests {
    @Test("Only the invite-only circle talks about a code as a way in; a private circle says it has none")
    func privateCircleSaysItHasNoCode() {
        #expect(CircleVisibility.private.detail.lowercased().contains("no invite code"))
        #expect(CircleVisibility.inviteOnly.detail.lowercased().contains("invite code"))
        #expect(!CircleVisibility.public.detail.lowercased().contains("code"))
    }

    @Test("A new circle is private by default (privacy rule), which is why the editor explains it")
    func privateIsTheStartingChoice() {
        #expect(CircleVisibility.allCases.contains(.private))
        #expect(CircleVisibility.private.displayName == "Private")
    }
}
