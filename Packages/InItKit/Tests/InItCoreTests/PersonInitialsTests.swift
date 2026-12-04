import InItCore
import Testing

@Suite("Initials skip punctuation")
struct PersonInitialsTests {
    @Test("A bracket or symbol is never shown as an initial")
    func skipsPunctuation() {
        #expect(PersonInitials.display(for: "Maya (sample)") == "MS")
        #expect(PersonInitials.display(for: "Sam Lee") == "SL")
        #expect(PersonInitials.display(for: "  ") == "?")
        #expect(PersonInitials.display(for: "— Ava") == "A")
        #expect(CircleIdentity.initials(from: "") == "·")
    }
}
