import Foundation
import SwiftUI
import Testing
@testable import InItCore
@testable import InItDesignSystem
@testable import InItFeatures

#if canImport(AppKit)
    import AppKit

    /// Where each probed view ended up, in the coordinate space of the view the probe is attached to.
    private struct ProbeFrames: PreferenceKey {
        static let defaultValue: [String: Anchor<CGRect>] = [:]
        static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
            value.merge(nextValue()) { $1 }
        }
    }

    /// Filled in while the view is laid out and drawn.
    private final class ProbeRecord: @unchecked Sendable {
        var container: CGSize = .zero
        var frames: [String: CGRect] = [:]
    }

    private extension View {
        func probe(_ name: String) -> some View {
            anchorPreference(key: ProbeFrames.self, value: .bounds) { [name: $0] }
        }

        /// Records the size this view was given and the placed frames of every probed view inside it.
        func recordingProbes(into record: ProbeRecord) -> some View {
            overlayPreferenceValue(ProbeFrames.self) { anchors in
                GeometryReader { proxy in
                    let _ = {
                        record.container = proxy.size
                        record.frames = anchors.mapValues { proxy[$0] }
                    }()
                    Color.clear
                }
            }
        }
    }

    /// Phase 10: rows that drew or reported more width than a phone has. A child wider than its column
    /// widens the whole scrolling stack, which then runs off both edges of the screen.
    @Suite("Layout overflow")
    @MainActor
    struct LayoutOverflowTests {
        /// The content column of an iPhone SE: 375 pt less the two screen margins.
        private static let compactColumn: CGFloat = 375 - 2 * Spacing.screenMargin

        private func reportedWidth(of view: some View, in column: CGFloat) -> CGFloat {
            NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: column, height: 10_000)).width
        }

        /// Lays the view out at `column` points wide and draws it, recording the probes.
        private func render(_ view: some View, width column: CGFloat) throws -> ProbeRecord {
            let record = ProbeRecord()
            let renderer = ImageRenderer(content: view.recordingProbes(into: record).frame(width: column))
            _ = try #require(renderer.nsImage)
            return record
        }

        private func expectInside(_ record: ProbeRecord, width: CGFloat, _ names: [String]) {
            for name in names {
                guard let frame = record.frames[name] else {
                    Issue.record("\(name) was not laid out")
                    continue
                }
                #expect(frame.minX >= -0.5, "\(name) starts left of the bounds: \(frame)")
                #expect(frame.maxX <= width + 0.5, "\(name) ends past the bounds (\(width)): \(frame)")
            }
        }

        @Test("Placed by FlowLayout, every chip stays inside the bounds, an oversized one included")
        func placedChipsStayInside() throws {
            let row = FlowLayout(spacing: Spacing.xs) {
                Chip("A label far longer than the narrow column it has been given", systemImage: "flag").probe("long")
                Chip("Short").probe("short")
                SelectableChip("Another long selectable label for a narrow column", isSelected: true) {}.probe("selectable")
            }
            let record = try render(row, width: 120)
            #expect(record.container.width <= 120.5)
            expectInside(record, width: 120, ["long", "short", "selectable"])
        }

        /// Guards the probe itself: a chip that cannot shrink (as every chip was before Phase 10) is
        /// caught drawing past the edge.
        @Test("The probe catches a chip that refuses to shrink")
        func probeCatchesRigidChip() throws {
            let row = FlowLayout(spacing: Spacing.xs) {
                Chip("A label far longer than the narrow column it has been given").fixedSize().probe("rigid")
            }
            let record = try render(row, width: 120)
            let frame = try #require(record.frames["rigid"])
            #expect(frame.maxX > 120)
        }

        @Test("With room, chips keep their full width, exactly as before they could shrink")
        func chipsKeepIdealWidthWithRoom() {
            let chip = Chip("Habit reduction", systemImage: "leaf")
            let selectable = SelectableChip("Friendly competition", isSelected: false) {}
            let unbounded = CGSize(width: CGFloat.infinity, height: .infinity)
            let idealChip = NSHostingController(rootView: chip).sizeThatFits(in: unbounded).width
            let idealSelectable = NSHostingController(rootView: selectable).sizeThatFits(in: unbounded).width
            #expect(reportedWidth(of: chip, in: 1000) == idealChip)
            #expect(reportedWidth(of: selectable, in: 1000) == idealSelectable)
        }

        @Test("A flow row beside a fixed button never runs under it")
        func flowBesideButtonDoesNotOverlap() throws {
            let row = HStack(spacing: Spacing.sm) {
                FlowLayout(spacing: Spacing.xs) {
                    Chip("Completed for this whole period", systemImage: "checkmark").probe("chip")
                    Text("12 of 20 pages").probe("text")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 60, height: 30).probe("button")
            }
            let record = try render(row, width: 160)
            let button = try #require(record.frames["button"])
            for name in ["chip", "text"] {
                let frame = try #require(record.frames[name])
                #expect(frame.maxX <= button.minX + 0.5, "\(name) overlaps the button: \(frame) vs \(button)")
            }
            expectInside(record, width: 160, ["chip", "text", "button"])
        }

        @Test("Asked for its minimum width, a flow row answers with a real width, not zero")
        func flowMinimumIsNotZero() {
            let row = FlowLayout(spacing: Spacing.xs) {
                Chip("Habit reduction", systemImage: "leaf")
                Chip("Circles", systemImage: "person.2")
            }
            #expect(reportedWidth(of: row, in: 0) > 0)
        }

        @Test("The check-in sheet's seven duration chips fit a compact phone")
        func checkInDurationsFit() {
            let chips = DurationPresetChips(minutes: .constant(15))
            #expect(reportedWidth(of: chips, in: Self.compactColumn) <= Self.compactColumn)
        }

        @Test("The three challenge kinds fit a compact phone")
        func challengeKindsFit() {
            let chips = ChallengeKindChips(selection: .constant(.collective))
            #expect(reportedWidth(of: chips, in: Self.compactColumn) <= Self.compactColumn)
        }

        /// The pattern used for the challenge cover and the circle banner (both are private parts of
        /// larger screens), with a local panorama standing in for the downloaded photo.
        @Test("A wide photo in a page-width frame fills the page instead of widening it")
        func wideCoverStaysInColumn() {
            let panorama = NSImage(size: NSSize(width: 3000, height: 300))
            let photo = Image(nsImage: panorama).resizable().aspectRatio(contentMode: .fill)
            // Framed directly, the photo reports the width its aspect ratio needs at that height.
            #expect(reportedWidth(of: photo.frame(height: 150).clipped(), in: Self.compactColumn) > Self.compactColumn)
            let contained = Color.clear.frame(height: 150).overlay { photo }.clipped()
            #expect(reportedWidth(of: contained, in: Self.compactColumn) <= Self.compactColumn)
        }
    }
#endif
