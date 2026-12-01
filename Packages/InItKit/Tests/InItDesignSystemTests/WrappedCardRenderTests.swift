import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

@Suite("Wrapped cards render")
@MainActor
struct WrappedCardRenderTests {
    private static func content(_ layout: WrappedCardContent.Layout, quiet: Bool = false) -> WrappedCardContent {
        WrappedCardContent(
            layout: layout, periodLabel: "Nov 29 – Dec 5", headline: quiet ? "A quiet week." : "Your week, in bloom.",
            subhead: "Here's what you grew these seven days.",
            stats: quiet ? [] : [
                .init(id: "a", value: "18", label: "commitments met", symbolName: "checkmark.seal.fill"),
                .init(id: "b", value: "5 of 6", label: "planned days kept", symbolName: "calendar"),
                .init(id: "c", value: "2h 10m", label: "of focus time", symbolName: "timer"),
                .init(id: "d", value: "2", label: "challenges completed", symbolName: "trophy.fill"),
            ],
            badges: quiet ? [] : [.init(id: "1", title: "Seven Leaves", artworkID: "seven-leaves", rarity: .uncommon)],
            style: MiloStyle(colorID: "peach", accessoryID: "glasses"), pod: layout == .circle ? .garden : nil, others: 3, isQuiet: quiet
        )
    }

    private func renders(_ content: WrappedCardContent, _ shape: ShareCardShape) -> Bool {
        let points = CGSize(width: 360, height: 360 / shape.aspectRatio)
        let renderer = ImageRenderer(
            content: WrappedShareCard(content: content, shape: shape, palette: .podLight).frame(width: points.width, height: points.height)
        )
        renderer.scale = 1
        #if canImport(UIKit)
            return renderer.uiImage.map { $0.size.width > 0 } ?? false
        #elseif canImport(AppKit)
            return renderer.nsImage.map { $0.size.width > 0 } ?? false
        #else
            return false
        #endif
    }

    @Test("Every layout draws in every shape, busy or quiet")
    func everyLayoutRenders() {
        for layout in WrappedCardContent.Layout.allCases {
            for shape in ShareCardShape.allCases {
                #expect(renders(Self.content(layout), shape), "\(layout) \(shape)")
                #expect(renders(Self.content(layout, quiet: true), shape), "quiet \(layout) \(shape)")
            }
        }
    }

    @Test("The spoken summary says everything on the card and nothing else")
    func spoken() {
        let busy = Self.content(.weekly).spokenSummary
        #expect(busy.contains("18 commitments met") && busy.contains("Seven Leaves"))
        let quiet = Self.content(.weekly, quiet: true).spokenSummary
        #expect(quiet.contains("Here's what you grew") && !quiet.contains("18"))
    }

    @Test("Share-card sheet PNGs for review", .enabled(if: RenderSheetTests.directory != nil))
    func sheet() {
        RenderSheetTests.render("wrapped-cards", scale: 2) {
            HStack(spacing: 16) {
                ForEach(WrappedCardContent.Layout.allCases, id: \.self) { layout in
                    WrappedShareCard(content: Self.content(layout), shape: .story, palette: .podLight).frame(width: 300, height: 533)
                }
            }
            .padding(16)
        }
    }
}
