import Foundation
import InItDesignSystem
import Testing

@Suite("Design system tokens")
struct ThemeTests {
    @Test("Hex initialiser decodes channels")
    func hex() {
        let value = ColorValue(hex: 0x1F3326)
        #expect(abs(value.red - 0x1F / 255.0) < 0.0001)
        #expect(abs(value.green - 0x33 / 255.0) < 0.0001)
        #expect(abs(value.blue - 0x26 / 255.0) < 0.0001)
        #expect(value.opacity == 1)
    }

    @Test("Themes round-trip through Codable so they can be persisted and user-edited")
    func codable() throws {
        let data = try JSONEncoder().encode(Theme.matcha)
        let decoded = try JSONDecoder().decode(Theme.self, from: data)
        #expect(decoded == Theme.matcha)
    }

    @Test("Unknown theme IDs fall back to the default")
    func fallback() {
        #expect(Theme.builtIn(id: "nope") == .matcha)
        #expect(Theme.builtIn(id: nil) == .matcha)
        #expect(Theme.builtIn(id: "matcha").name == "Matcha")
    }

    @Test("Dark and light palettes differ and resolve by appearance")
    func palettes() {
        #expect(Theme.matcha.light != Theme.matcha.dark)
        #expect(Theme.matcha.palette(isDark: true) == .matchaDark)
        #expect(Theme.matcha.palette(isDark: false) == .matchaLight)
    }

    @Test("Reduced motion disables animations")
    func motion() {
        #expect(Motion.standard(reduceMotion: true) == nil)
        #expect(Motion.standard(reduceMotion: false) != nil)
        #expect(Motion.gentleLoop(reduceMotion: true) == nil)
    }
}
