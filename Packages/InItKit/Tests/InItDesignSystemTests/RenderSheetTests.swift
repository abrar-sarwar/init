import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

/// Renders design sheets to PNG for visual review. Runs only when `INIT_RENDER_DIR` names a
/// folder, so ordinary test runs stay fast and write nothing:
///
///     INIT_RENDER_DIR=/tmp/sheets swift test --filter RenderSheetTests
@Suite("Design sheets")
@MainActor
struct RenderSheetTests {
    nonisolated static var directory: URL? {
        ProcessInfo.processInfo.environment["INIT_RENDER_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func render(_ name: String, scale: CGFloat = 2, @ViewBuilder _ content: () -> some View) {
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let renderer = ImageRenderer(content: content().environment(\.colors, ResolvedColors(palette: .podLight)))
        renderer.scale = scale
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: directory.appendingPathComponent("\(name).png"))
        #endif
    }

    @Test("Milo character sheet", .enabled(if: directory != nil))
    func characterSheet() {
        Self.render("milo-states") {
            let states = MiloAnimationState.allCases
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Array(stride(from: 0, to: states.count, by: 6)), id: \.self) { start in
                    HStack(spacing: 16) {
                        ForEach(states[start ..< min(start + 6, states.count)]) { state in
                            VStack(spacing: 6) {
                                MiloAvatarView(state: state, size: 110, animated: false)
                                Text(state.rawValue).font(.system(size: 13, weight: .semibold, design: .rounded))
                            }
                        }
                    }
                }
            }
            .padding(24)
            .background(Color(red: 0.98, green: 0.96, blue: 0.9))
        }
    }

    static func peas(_ count: Int) -> [GardenState.Pea] {
        (0 ..< count)
            .map { GardenState.Pea(id: "pea\($0)", anchorSlot: $0 % 3, index: $0 / 3, accent: GardenPalette.Accent.allCases[$0 % 6]) }
    }

    static func leaves(_ count: Int) -> [GardenState.Leaf] {
        (0 ..< count).map { GardenState.Leaf(id: "leaf\($0)", tone: $0, accent: GardenPalette.Accent.allCases[$0 % 6]) }
    }

    /// The onboarding garden at each step of the story, in order.
    static let story: [(String, GardenState, MiloAnimationState)] = [
        ("soil", .empty, .carrying),
        ("planted", GardenState(isPlanted: true, growth: 0), .planting),
        ("sprout", GardenState(isPlanted: true, growth: 0.16), .watching),
        ("1 interest", GardenState(isPlanted: true, growth: GardenState.growth(forLeaves: 1), leaves: leaves(1)), .curious),
        ("4 interests", GardenState(isPlanted: true, growth: GardenState.growth(forLeaves: 4), leaves: leaves(4)), .flexing),
        ("goal", GardenState(isPlanted: true, growth: 0.78, leaves: leaves(4), hasBud: true), .watering),
        ("commitment", GardenState(isPlanted: true, growth: 0.8, leaves: leaves(4), hasBud: true, hasSupport: true), .proud),
        ("friends", GardenState(isPlanted: true, growth: 0.85, leaves: leaves(4), hasBud: true, hasSupport: true, companions: 3), .waving),
        (
            "together",
            GardenState(
                isPlanted: true,
                growth: 0.9,
                leaves: leaves(4),
                hasBud: true,
                hasSupport: true,
                companions: 3,
                companionsTogether: true
            ),
            .proud
        ),
        (
            "pod",
            GardenState(
                isPlanted: true,
                growth: 1,
                leaves: leaves(4),
                hasBud: true,
                hasSupport: true,
                companions: 3,
                companionsTogether: true,
                hasPod: true
            ),
            .celebrating
        ),
        ("1 pea", GardenState(isPlanted: true, growth: 0.8, leaves: leaves(3), peas: peas(1), hasBud: true, hasSupport: true), .happy),
        ("3 peas", GardenState(isPlanted: true, growth: 0.8, leaves: leaves(3), peas: peas(3), hasBud: true, hasSupport: true), .proud),
        (
            "6 peas (two pods)",
            GardenState(isPlanted: true, growth: 0.9, leaves: leaves(5), peas: peas(6), hasBud: true, hasSupport: true),
            .excited
        ),
        ("17 interests", GardenState(isPlanted: true, growth: GardenState.growth(forLeaves: 17), leaves: leaves(17)), .excited),
    ]

    @Test("Onboarding garden sheet", .enabled(if: directory != nil))
    func gardenSheet() {
        Self.render("garden-story") {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(300), spacing: 20), count: 3), spacing: 20) {
                ForEach(Self.story, id: \.0) { step in
                    VStack(spacing: 4) {
                        GardenView(state: step.1, milo: step.2).frame(width: 300)
                        Text(step.0).font(.system(size: 13, weight: .semibold, design: .rounded))
                    }
                }
            }
            .padding(24)
            .background(Color(red: 0.98, green: 0.96, blue: 0.9))
        }
    }

    @Test("Interest illustration sheet", .enabled(if: directory != nil))
    func interestSheet() {
        let keys = [
            "fitness",
            "reading",
            "education",
            "music",
            "creative",
            "hobby",
            "personalProjects",
            "sports",
            "wellness",
            "sleep",
            "relationships",
            "habitReduction"
        ]
        Self.render("interest-art") {
            VStack(alignment: .leading, spacing: 18) {
                ForEach([0.0, 0.5], id: \.self) { phase in
                    Text(phase == 0 ? "At rest" : "Mid-reaction").font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: 8), count: 6), spacing: 14) {
                        ForEach(keys, id: \.self) { key in
                            VStack(spacing: 4) {
                                ZStack {
                                    Circle().fill(Color(red: 0.1, green: 0.14, blue: 0.11)).frame(width: 92, height: 92)
                                    InterestArt(key, phase: phase, size: 76)
                                }
                                Text(key).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.8))
                            }
                        }
                    }
                }
            }
            .padding(24)
            .background(Color(red: 0.063, green: 0.082, blue: 0.067))
        }
    }

    @Test("Time-lapse sheet", .enabled(if: directory != nil))
    func timelapseSheet() {
        let leaves = GardenState(leaves: (0 ..< 4).map { GardenState.Leaf(
            id: "l\($0)",
            tone: $0,
            accent: GardenPalette.Accent.allCases[$0 % 6]
        ) }).leaves
        Self.render("timelapse", scale: 1) {
            HStack(spacing: 12) {
                ForEach([0.0, 1, 2, 3, 4, 5, 5.5, 6], id: \.self) { step in
                    VStack(spacing: 4) {
                        LifetimeScene(leaves: leaves, age: step, time: 0, style: nil, milo: .happy)
                            .frame(width: 300, height: 560)
                            .clipped()
                        Text(TimelapseTimeline.dayText(atAge: step)).font(.system(size: 14, weight: .bold, design: .rounded))
                    }
                }
            }
            .padding(16)
            .background(Color(red: 0.98, green: 0.96, blue: 0.9))
        }
    }

    @Test("Time-lapse large frames", .enabled(if: directory != nil))
    func timelapseLargeFrames() {
        let leaves = GardenState(leaves: (0 ..< 3).map { GardenState.Leaf(
            id: "l\($0)",
            tone: $0,
            accent: GardenPalette.Accent.allCases[$0 % 6]
        ) }).leaves
        for (name, age) in [("day-7", 1.0), ("day-60", 3.0), ("day-200", 5.0), ("day-365", 6.0)] {
            Self.render("frame-\(name)", scale: 1.5) {
                LifetimeScene(leaves: leaves, age: age, time: 0, style: nil, milo: .waving)
                    .frame(width: 390, height: 844)
                    .background(Color(red: 0.98, green: 0.96, blue: 0.9))
            }
        }
    }

    @Test("Watering scene", .enabled(if: directory != nil))
    func wateringSheet() {
        Self.render("watering", scale: 2) {
            VStack(spacing: 12) {
                GardenView(
                    state: GardenState(
                        isPlanted: true,
                        growth: 0.8,
                        leaves: Self.leaves(4),
                        peas: Self.peas(3),
                        hasBud: true,
                        hasSupport: true
                    ),
                    milo: .watering, miloX: 0.46, isWatering: true, zoom: 1.1, headroom: 8
                )
                .frame(width: 360)
            }
            .padding(16)
            .background(Color(red: 0.98, green: 0.96, blue: 0.9))
        }
    }

    @Test("Time-lapse with commitments", .enabled(if: directory != nil))
    func timelapsePeas() {
        let leaves = GardenState(leaves: (0 ..< 4).map { GardenState.Leaf(
            id: "l\($0)",
            tone: $0,
            accent: GardenPalette.Accent.allCases[$0 % 6]
        ) }).leaves
        // Eight on one interest's leaf, two on another's.
        let peas = (0 ..< 8).map { GardenState.Pea(id: "a\($0)", anchorSlot: 0, index: $0, accent: .sage) }
            + (0 ..< 2).map { GardenState.Pea(id: "b\($0)", anchorSlot: 1, index: $0, accent: .sky) }
        Self.render("timelapse-peas", scale: 1.5) {
            HStack(spacing: 12) {
                ForEach([0.0, 2, 6], id: \.self) { age in
                    LifetimeScene(leaves: leaves, peas: peas, age: age, time: 0, style: nil, milo: .happy)
                        .frame(width: 300, height: 560)
                        .clipped()
                }
            }
            .padding(12)
            .background(Color(red: 0.98, green: 0.96, blue: 0.9))
        }
    }
}
