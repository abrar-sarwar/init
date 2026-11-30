import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

@Suite("Pod layout and rendering")
@MainActor
struct PodTests {
    @Test("An empty circle still has a pod, with no seats")
    func empty() {
        let layout = PodLayout(count: 0, availableWidth: 320)
        #expect(layout.slots.isEmpty)
        #expect(layout.size.width > 0 && layout.size.height > 0)
        #expect(PodLayout.visibleCount(memberCount: 0, availableWidth: 320) == (0, 0))
        #expect(PodView.summary(names: [], overflow: 0) == "An empty pod")
    }

    @Test("Small circles (two to four) seat everyone at a comfortable size")
    func small() {
        for count in 2 ... 4 {
            let (visible, overflow) = PodLayout.visibleCount(memberCount: count, availableWidth: 340)
            #expect(visible == count)
            #expect(overflow == 0)
            let layout = PodLayout(count: visible, availableWidth: 340)
            #expect(layout.slots.count == count)
            #expect(layout.peaSize >= 56, "\(count) members should not be drawn small")
            #expect(layout.size.width <= 340.5)
        }
    }

    @Test("Medium circles (five to eight) tighten up instead of dropping anyone")
    func medium() {
        var previous = CGFloat.greatestFiniteMagnitude
        for count in 5 ... 8 {
            let (visible, overflow) = PodLayout.visibleCount(memberCount: count, availableWidth: 340)
            #expect(visible == count)
            #expect(overflow == 0)
            let layout = PodLayout(count: visible, availableWidth: 340)
            #expect(layout.peaSize <= previous, "more members never means bigger Milos")
            #expect(layout.peaSize >= PodLayout.minimumPeaSize)
            #expect(layout.size.width <= 340.5)
            previous = layout.peaSize
        }
    }

    @Test("Large circles show a representative few and an accurate count of the rest")
    func large() {
        let (visible, overflow) = PodLayout.visibleCount(memberCount: 28, availableWidth: 340)
        #expect(visible == PodLayout.representativeCount)
        #expect(overflow == 23)
        #expect(visible + overflow == 28)
        let hundreds = PodLayout.visibleCount(memberCount: 1204, availableWidth: 340)
        #expect(hundreds.visible == 5)
        #expect(hundreds.overflow == 1199)
    }

    @Test("A narrow space shows fewer Milos rather than unreadable ones, and still counts everyone")
    func compact() {
        let (visible, overflow) = PodLayout.visibleCount(memberCount: 8, availableWidth: 110)
        #expect(visible < 8)
        #expect(visible >= 1)
        #expect(visible + overflow == 8)
        #expect(PodLayout(count: visible, availableWidth: 110).peaSize >= PodLayout.minimumPeaSize)
    }

    @Test("Seats run left to right inside the pod, level at the ends and lowest in the middle")
    func seats() throws {
        let layout = PodLayout(count: 5, availableWidth: 340)
        let xs = layout.slots.map(\.center.x)
        #expect(xs == xs.sorted())
        #expect(try #require(xs.first) > 0 && #require(xs.last) < layout.size.width)
        let ys = layout.slots.map(\.center.y)
        #expect(ys[2] == ys.max(), "the pod sags in the middle")
        #expect(abs(ys[0] - ys[4]) < 0.001)
        #expect(layout.slots[2].zIndex > layout.slots[0].zIndex)
        #expect(layout.slots[2].size > layout.slots[0].size)
    }

    @Test("Adding and removing a member reflows the same pod")
    func membershipChanges() {
        let three = PodLayout(count: 3, availableWidth: 340)
        let four = PodLayout(count: 4, availableWidth: 340)
        #expect(four.slots.count == three.slots.count + 1)
        #expect(four.size.width >= three.size.width)
        #expect(PodLayout(count: 3, availableWidth: 340) == three, "layout is a pure function of its inputs")
    }

    @Test("The pod is described in words for people who can't see it")
    func summary() {
        #expect(PodView.summary(names: ["Alex"], overflow: 0) == "Pod with Alex")
        #expect(PodView.summary(names: ["Alex", "Jordan"], overflow: 0) == "Pod with Alex and Jordan")
        #expect(PodView.summary(names: ["Alex", "Jordan", "Taylor"], overflow: 0) == "Pod with Alex, Jordan and Taylor")
        #expect(PodView.summary(names: ["Alex", "Jordan"], overflow: 23) == "Pod with Alex, Jordan and 23 more")
        #expect(PodView.summary(names: [], overflow: 12) == "Pod with 12 members")
        #expect(PodView.summary(names: ["Alex"], overflow: 0, isClosed: true).contains("closed pod"))
    }

    @Test("A circle's pod follows its theme unless the admins picked one, and unknown ids fall back")
    func styles() {
        #expect(PodStyle.resolve(id: nil) == .garden)
        #expect(PodStyle.resolve(id: nil, themeID: "lavender") == .plum)
        #expect(PodStyle.resolve(id: "berry", themeID: "lavender") == .berry)
        #expect(PodStyle.resolve(id: "from-a-newer-build", themeID: "ocean") == .sky)
        #expect(Set(PodStyle.all.map(\.id)).count == PodStyle.all.count)
    }

    @Test("Confetti is deterministic and fades out by the end of the burst")
    func confetti() {
        let first = ConfettiBurst.piece(3, of: 22, progress: 0.5, spread: 160)
        let again = ConfettiBurst.piece(3, of: 22, progress: 0.5, spread: 160)
        #expect(first.offset == again.offset)
        #expect(ConfettiBurst.piece(3, of: 22, progress: 0, spread: 160).offset == .zero)
        #expect(ConfettiBurst.piece(3, of: 22, progress: 1, spread: 160).opacity == 0)
    }

    #if canImport(AppKit)
        /// Draws pods of several sizes. Set INIT_RENDER_DIR to keep the PNG for review.
        @Test("Pods of every size render to a non-empty image")
        func gallery() throws {
            let looks: [MiloStyle] = [
                MiloStyle(accessoryID: "glasses"), MiloStyle(colorID: "peach", hatID: "beanie"),
                MiloStyle(colorID: "sky", accessoryID: "headphones"), MiloStyle(colorID: "lilac", outfitID: "scholar"),
                MiloStyle(colorID: "butter", hatID: "cap"), MiloStyle(colorID: "berry", accessoryID: "bow"),
                MiloStyle(colorID: "oat", outfitID: "chef"), MiloStyle(colorID: "cocoa", hatID: "flower"),
            ]
            let people = looks.enumerated().map { PodMember(
                id: "m\($0.offset)",
                name: "Sample \($0.offset)",
                style: $0.element,
                isViewer: $0.offset == 0
            ) }
            let view = VStack(spacing: 44) {
                PodView(members: Array(people.prefix(1)), animated: false, width: 340, showsViewerTag: true)
                PodView(members: Array(people.prefix(3)), animated: false, width: 340)
                PodView(members: Array(people.prefix(4)), style: .sunset, mood: .celebrating, animated: false, width: 340)
                PodView(members: people, style: .sky, animated: false, width: 340)
                PodView(members: Array(people.prefix(5)), overflow: 23, style: .plum, animated: false, width: 340)
                HStack(spacing: 32) {
                    PodView(members: Array(people.prefix(3)), overflow: 9, animated: false, width: 120)
                    PodView(members: [], isClosed: true, animated: false, width: 120)
                    PodView(members: [], style: .butter, animated: false, width: 120)
                }
            }
            .padding(40)
            .frame(width: 440)
            .background(Palette.podLight.background.color)
            .environment(\.colors, ResolvedColors(palette: .podLight))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try #require(renderer.nsImage)
            #expect(image.size.width > 0 && image.size.height > 0)
            if let dir = ProcessInfo.processInfo.environment["INIT_RENDER_DIR"],
               let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("pods.png"))
            }
        }
    #endif
}
