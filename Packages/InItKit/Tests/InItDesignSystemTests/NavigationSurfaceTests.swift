import InItDesignSystem
import Testing

@Suite("Navigation bar surface")
struct NavigationSurfaceTests {
    @Test("Liquid Glass where the system has it, solid with Reduce Transparency or without it")
    func surfaceStyle() {
        #expect(NavigationSurfaceStyle.resolve(glassAvailable: true, reduceTransparency: false) == .glass)
        #expect(NavigationSurfaceStyle.resolve(glassAvailable: true, reduceTransparency: true) == .solid)
        #expect(NavigationSurfaceStyle.resolve(glassAvailable: false, reduceTransparency: false) == .solid)
        #expect(NavigationSurfaceStyle.glassTintOpacity > 0.5 && NavigationSurfaceStyle.glassTintOpacity < 1)
    }
}
