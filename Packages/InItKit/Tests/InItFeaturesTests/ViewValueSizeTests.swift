import SwiftUI
import Testing
@testable import InItDesignSystem
@testable import InItFeatures

/// Nearly every view stores `AppDependencies` and `@Environment(\.colors)`, often many times over in one `body`. As
/// 3 KB and 1 KB values they overflowed the iPhone's 1 MB main-thread stack during SwiftUI updates (builds 447/448
/// crashed on Today and Profile; the simulator's larger stack hid it). Both must stay single pointers.
@Suite("View value sizes")
struct ViewValueSizeTests {
    @Test func appDependenciesIsOnePointer() {
        #expect(MemoryLayout<AppDependencies>.size == MemoryLayout<Int>.size)
    }

    @Test func resolvedColorsIsOnePointer() {
        #expect(MemoryLayout<ResolvedColors>.size == MemoryLayout<Int>.size)
    }

    @Test func copiesOfDependenciesStayIndependent() {
        let original = AppDependencies.preview
        var copy = original
        copy.miloDeveloperTools = !original.miloDeveloperTools
        #expect(copy.miloDeveloperTools != original.miloDeveloperTools)
    }

    @Test func colorsCompareByPalette() {
        #expect(ResolvedColors(palette: .matchaLight) == ResolvedColors(palette: .matchaLight))
    }
}
