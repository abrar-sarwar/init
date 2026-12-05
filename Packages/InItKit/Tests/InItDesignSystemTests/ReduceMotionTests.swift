import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem
#if canImport(AppKit)
    import AppKit
#endif

/// Req 22: Reduce Motion is honoured, and it is the SYSTEM setting that drives it (`accessibilityReduceMotion`), not only
/// the Developer Tools preview toggle. Views read `\.reducedMotionEnabled`; these tests set the system value the way iOS
/// does (`_accessibilityReduceMotion`, the writable side of `accessibilityReduceMotion`) and render real pixels.
@Suite("Req 22: Reduce Motion")
@MainActor
struct ReduceMotionTests {
    @Test("The app's reduce-motion value follows the system setting")
    func followsSystemSetting() {
        var environment = EnvironmentValues()
        #expect(!environment.accessibilityReduceMotion && !environment.reducedMotionEnabled)
        environment._accessibilityReduceMotion = true
        #expect(environment.accessibilityReduceMotion, "the system setting as iOS reports it")
        #expect(environment.reducedMotionEnabled, "the system setting alone turns motion off")
        #if DEBUG
            environment.previewReduceMotion = true
            #expect(environment.reducedMotionEnabled)
            environment._accessibilityReduceMotion = false
            #expect(environment.reducedMotionEnabled, "the developer preview toggle also works, in debug builds only")
            environment.previewReduceMotion = false
            #expect(!environment.reducedMotionEnabled)
        #endif
    }

    @Test("Every shared animation is off, and a reaction is not held, under Reduce Motion")
    func motionTokens() {
        #expect(Motion.snappy(reduceMotion: true) == nil && Motion.snappy(reduceMotion: false) != nil)
        #expect(Motion.bouncy(reduceMotion: true) == nil && Motion.bouncy(reduceMotion: false) != nil)
        #expect(Motion.scene(reduceMotion: true) == nil && Motion.scene(reduceMotion: false) != nil)
        #expect(Motion.tour(reduceMotion: true) == nil && Motion.tour(reduceMotion: false) != nil)
        #expect(Motion.loop(duration: 2, reduceMotion: true) == nil && Motion.loop(duration: 2, reduceMotion: false) != nil)
        #expect(Motion.reactionHold(reduceMotion: true) == .zero && Motion.reactionHold(reduceMotion: false) > .zero)
    }

    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        /// Draws `view` at 1x with the system Reduce Motion setting on or off. Returns the bitmap.
        private func render(_ view: some View, reduceMotion: Bool, side: CGFloat) throws -> NSBitmapImageRep {
            let content = view
                .environment(\._accessibilityReduceMotion, reduceMotion)
                .environment(\.colors, ResolvedColors(palette: .matchaLight))
                .frame(width: side, height: side)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 1
            let image = try #require(renderer.nsImage)
            let tiff = try #require(image.tiffRepresentation)
            return try #require(NSBitmapImageRep(data: tiff))
        }

        /// The box around every visible pixel, as (width, height); zero when nothing is drawn.
        private func paintedExtent(_ bitmap: NSBitmapImageRep) -> (width: Int, height: Int) {
            var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
            for x in 0 ..< bitmap.pixelsWide {
                for y in 0 ..< bitmap.pixelsHigh where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
            return maxX < 0 ? (0, 0) : (maxX - minX + 1, maxY - minY + 1)
        }

        private func png(_ bitmap: NSBitmapImageRep) -> Data? {
            bitmap.representation(using: .png, properties: [:])
        }

        @Test("Confetti under the system Reduce Motion setting is drawn already scattered, and holds still")
        func confettiReducedPath() throws {
            let burst = ConfettiBurst(isActive: true, spread: 120)
            let reduced = try render(burst, reduceMotion: true, side: 300)
            let reducedExtent = paintedExtent(reduced)
            // The still path places every piece once, part-way out (progress 0.42): spread across the burst.
            #expect(reducedExtent.width > 120 && reducedExtent.height > 60, "reduced confetti: \(reducedExtent)")
            // Drawn again later it is the same picture: nothing flies.
            let again = try render(burst, reduceMotion: true, side: 300)
            #expect(png(reduced) == png(again))

            // Without it, the burst is animated and starts with every piece at the centre.
            let animatedExtent = try paintedExtent(render(burst, reduceMotion: false, side: 300))
            #expect(animatedExtent.width < reducedExtent.width / 2, "animated confetti at its first frame: \(animatedExtent)")
        }

        @Test("An epic badge's shimmer stays put under the system Reduce Motion setting")
        func badgeShimmerReducedPath() throws {
            let badge = AchievementBadgeView(artworkID: "pod-open", rarity: .epic, size: 96, animated: true)
            let reduced = try png(render(badge, reduceMotion: true, side: 96))
            let moving = try png(render(badge, reduceMotion: false, side: 96))
            // Reduced: the band rests on the badge, as on a badge that never animates. Animated: it starts off the
            // badge and sweeps across, so the first frame differs.
            let still = try png(render(
                AchievementBadgeView(artworkID: "pod-open", rarity: .epic, size: 96, animated: false),
                reduceMotion: false,
                side: 96
            ))
            #expect(reduced == still)
            #expect(moving != reduced)
        }
    #endif
}
