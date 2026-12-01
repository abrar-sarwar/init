import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    import AppKit
#endif

/// Badge artwork and rarity materials. These render real pixels (macOS ImageRenderer) so a glyph that
/// draws nothing, or two tiers that look identical, fails here instead of in a screenshot review.
@Suite("Achievement badge artwork")
@MainActor
struct AchievementBadgeTests {
    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        static func pixels(_ view: some View, palette: Palette = .podLight, side: CGFloat = 96) -> Data? {
            let renderer = ImageRenderer(content: view.environment(\.colors, ResolvedColors(palette: palette)).frame(
                width: side,
                height: side
            ))
            renderer.scale = 1
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
            return bitmap.representation(using: .png, properties: [:])
        }

        /// Share of pixels that are not fully transparent.
        static func coverage(_ data: Data) -> Double {
            guard let bitmap = NSBitmapImageRep(data: data) else { return 0 }
            var painted = 0
            for x in 0 ..< bitmap.pixelsWide {
                for y in 0 ..< bitmap.pixelsHigh where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                    painted += 1
                }
            }
            return Double(painted) / Double(max(bitmap.pixelsWide * bitmap.pixelsHigh, 1))
        }
    #endif

    @Test("Five rarities have five different materials, in light and dark")
    func raritiesAreDistinct() throws {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            for palette in [Palette.podLight, Palette.podDark] {
                var seen: [Data] = []
                for rarity in BadgeRarity.allCases {
                    let data = try #require(Self.pixels(AchievementBadgeView(artworkID: "pod-single", rarity: rarity), palette: palette))
                    #expect(Self.coverage(data) > 0.3, "\(rarity) draws a plate")
                    #expect(!seen.contains(data), "\(rarity) differs from every lower tier")
                    seen.append(data)
                }
            }
        #endif
    }

    @Test("Every catalog artwork id draws its own glyph, not the fallback pod")
    func everyArtworkDraws() throws {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            let fallback = try #require(Self.pixels(AchievementBadgeView(artworkID: "no-such-art", rarity: .common)))
            var seen: [Data] = []
            for id in BadgeArtwork.knownIDs {
                let data = try #require(Self.pixels(AchievementBadgeView(artworkID: id, rarity: .common)))
                #expect(data != fallback || id == "pod-single", "\(id) is drawn")
                #expect(!seen.contains(data), "\(id) differs from the other drawings")
                seen.append(data)
            }
        #endif
    }

    @Test("A locked badge is a silhouette: it differs from the earned one and shows progress")
    func lockedLooksDifferent() throws {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            let earned = try #require(Self.pixels(AchievementBadgeView(artworkID: "lotus", rarity: .rare)))
            let locked = try #require(Self.pixels(AchievementBadgeView(artworkID: "lotus", rarity: .rare, state: .locked(progress: 0))))
            let halfway = try #require(Self.pixels(AchievementBadgeView(artworkID: "lotus", rarity: .rare, state: .locked(progress: 0.5))))
            #expect(earned != locked)
            #expect(locked != halfway, "progress is visible")
        #endif
    }

    @Test("Badge artwork ids are lowercase kebab-case")
    func idsAreStable() {
        for id in BadgeArtwork.knownIDs {
            #expect(id.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil, "\(id)")
        }
        #expect(Set(BadgeArtwork.knownIDs).count == BadgeArtwork.knownIDs.count)
    }

    /// `INIT_RENDER_DIR=/path swift test --filter AchievementBadgeTests` writes review sheets.
    @Test("Badge sheets", .enabled(if: RenderSheetTests.directory != nil))
    func sheets() {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            guard let directory = RenderSheetTests.directory else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            func write(_ name: String, _ palette: Palette, _ content: some View) {
                let renderer = ImageRenderer(content: content.environment(\.colors, ResolvedColors(palette: palette)))
                renderer.scale = 2
                guard let image = renderer.nsImage, let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                      let png = bitmap.representation(using: .png, properties: [:]) else { return }
                try? png.write(to: directory.appendingPathComponent("\(name).png"))
            }
            for (label, palette) in [("light", Palette.podLight), ("dark", Palette.podDark)] {
                let background = palette.background.color
                write("badges-rarity-\(label)", palette, HStack(spacing: 18) {
                    ForEach(BadgeRarity.allCases, id: \.self) { rarity in
                        VStack(spacing: 8) {
                            AchievementBadgeView(artworkID: "pod-open", rarity: rarity, size: 96)
                            AchievementBadgeView(artworkID: "pod-open", rarity: rarity, state: .locked(progress: 0.6), size: 64)
                        }
                    }
                }.padding(24).background(background))
                let ids = BadgeArtwork.knownIDs
                write("badges-glyphs-\(label)", palette, VStack(spacing: 14) {
                    ForEach(Array(stride(from: 0, to: ids.count, by: 7)), id: \.self) { start in
                        HStack(spacing: 14) {
                            ForEach(Array(ids[start ..< min(start + 7, ids.count)].enumerated()), id: \.element) { offset, id in
                                AchievementBadgeView(artworkID: id, rarity: BadgeRarity.allCases[(start + offset) % 5], size: 80)
                            }
                        }
                    }
                }.padding(24).background(background))
            }
        #endif
    }
}
