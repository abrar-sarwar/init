import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem
@testable import InItFeatures

#if canImport(AppKit)
    import AppKit

    /// Phase 10: rows that used to report more width than a phone has. A child wider than its column
    /// widens the whole scrolling stack, which then runs off both edges of the screen.
    @Suite("Layout overflow")
    @MainActor
    struct LayoutOverflowTests {
        /// The content column of an iPhone SE: 375 pt less the two screen margins.
        private static let compactColumn: CGFloat = 375 - 2 * Spacing.screenMargin

        private func width(of view: some View, in column: CGFloat) -> CGFloat {
            NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: column, height: 10_000)).width
        }

        private func durationChips(wrapping: Bool) -> some View {
            let chips = ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { minutes in
                SelectableChip("\(minutes)m", isSelected: minutes == 15) {}
            }
            return Group {
                if wrapping {
                    FlowLayout(spacing: Spacing.sm) { chips }
                } else {
                    HStack(spacing: Spacing.sm) { chips }
                }
            }
        }

        @Test("The check-in sheet's seven duration chips fit a compact phone once they wrap")
        func durationChipsWrap() {
            // The row as it was is wider than the column: that is the overflow being fixed.
            #expect(width(of: durationChips(wrapping: false), in: Self.compactColumn) > Self.compactColumn)
            #expect(width(of: durationChips(wrapping: true), in: Self.compactColumn) <= Self.compactColumn)
        }

        @Test("The three challenge kinds fit a compact phone once they wrap")
        func challengeKindsWrap() {
            let row = FlowLayout(spacing: Spacing.xs) {
                ForEach(["Together", "Side by side", "Friendly competition"], id: \.self) {
                    SelectableChip($0, isSelected: false) {}
                }
            }
            #expect(width(of: row, in: Self.compactColumn) <= Self.compactColumn)
        }

        @Test("A chip wider than a whole row never reports more than the row")
        func oversizedChipIsClamped() {
            let row = FlowLayout(spacing: Spacing.xs) {
                Chip("A label far longer than the narrow column it has been given")
                Chip("Short")
            }
            #expect(width(of: row, in: 120) <= 120)
        }

        @Test("A wide cover photo fills the page width instead of widening it")
        func wideCoverStaysInColumn() {
            let panorama = NSImage(size: NSSize(width: 3000, height: 300))
            let photo = Image(nsImage: panorama).resizable().aspectRatio(contentMode: .fill)
            // Framed directly, the photo reports the width its aspect ratio needs at that height.
            #expect(width(of: photo.frame(height: 150).clipped(), in: Self.compactColumn) > Self.compactColumn)
            let contained = Color.clear.frame(height: 150).overlay { photo }.clipped()
            #expect(width(of: contained, in: Self.compactColumn) <= Self.compactColumn)
        }
    }
#endif
