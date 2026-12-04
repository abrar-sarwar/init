import InItDesignSystem
import Testing

@Suite("Default banner seed")
struct BannerSeedTests {
    @Test("the default banner is the same on every launch, and never negative")
    func stableSeed() {
        // A fixed value, so a launch-randomised hash would fail here.
        #expect(Banner.seed(for: "ab") == 97 * 31 + 98)
        #expect(Banner.seed(for: "sam.rivera") == Banner.seed(for: "sam.rivera"))
        #expect(Banner.seed(for: String(repeating: "zz", count: 500)) >= 0)
        #expect(Banner.seed(for: "") == 0)
    }
}
