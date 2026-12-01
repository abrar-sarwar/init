import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    import AppKit

    /// Every wardrobe item the reward catalog hands out has to be something the mascot really draws: the
    /// picture with it on differs from the picture without it. Also writes a review sheet when
    /// `INIT_RENDER_DIR` names a folder.
    @Suite("Reward wardrobe layers")
    @MainActor
    struct RewardLayerTests {
        static let newHats = ["laurel", "canopy", "gradcap", "frostcap", "tulip", "acorn"]
        static let newAccessories = ["ember", "podpin", "sweatband", "charm", "lei"]
        static let newShoes = ["hikers", "trailblazers"]
        static let newBackdrops = ["summit", "firstlight", "garden"]
        static let newDecorations = ["fireflies", "lanterns"]

        static func png(_ style: MiloStyle, backdrop: Bool = false) -> Data? {
            let content = MiloAvatarView(state: .happy, size: 120, style: style, showsBackdrop: backdrop, animated: false)
                .frame(width: 220, height: 220)
                .background(Color.white)
                .environment(\.colors, ResolvedColors(palette: .podLight))
            let renderer = ImageRenderer(content: content)
            renderer.scale = 1
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else {
                return nil
            }
            return bitmap.representation(using: .png, properties: [:])
        }

        @Test("Each new hat, accessory, shoe, backdrop and decoration is drawn, and the enum knows it")
        func everyNewItemIsDrawn() throws {
            let plain = try #require(Self.png(MiloStyle()))
            let plainBackdrop = try #require(Self.png(MiloStyle(), backdrop: true))
            for id in Self.newHats {
                #expect(MiloStyle.Hat(rawValue: id) != nil, "\(id) is a Hat")
                #expect(try Self.png(MiloStyle(hatID: id)) != plain, "hat \(id) draws nothing")
            }
            for id in Self.newAccessories {
                #expect(MiloStyle.Accessory(rawValue: id) != nil, "\(id) is an Accessory")
                #expect(try Self.png(MiloStyle(accessoryID: id)) != plain, "accessory \(id) draws nothing")
            }
            for id in Self.newShoes {
                #expect(MiloStyle.Shoes(rawValue: id) != nil, "\(id) is a Shoes")
                #expect(try Self.png(MiloStyle(shoesID: id)) != plain, "shoes \(id) draw nothing")
            }
            for id in Self.newBackdrops {
                #expect(MiloStyle.Backdrop(rawValue: id) != nil, "\(id) is a Backdrop")
                #expect(try Self.png(MiloStyle(backgroundID: id), backdrop: true) != plainBackdrop, "backdrop \(id) draws nothing")
            }
            for id in Self.newDecorations {
                #expect(MiloStyle.Decoration(rawValue: id) != nil, "\(id) is a Decoration")
                #expect(try Self.png(MiloStyle(decorationID: id)) != plain, "decoration \(id) draws nothing")
            }
        }

        @Test("New items differ from one another, so no two rewards look the same")
        func itemsAreDistinct() throws {
            var seen: [Data: String] = [:]
            for id in Self.newHats {
                let data = try #require(Self.png(MiloStyle(hatID: id)))
                #expect(seen[data] == nil, "hat \(id) looks like \(seen[data] ?? "")")
                seen[data] = "hat \(id)"
            }
            for id in Self.newAccessories {
                let data = try #require(Self.png(MiloStyle(accessoryID: id)))
                #expect(seen[data] == nil, "accessory \(id) looks like \(seen[data] ?? "")")
                seen[data] = "accessory \(id)"
            }
        }

        @Test("Reward sheet", .enabled(if: RenderSheetTests.directory != nil))
        func sheet() {
            RenderSheetTests.render("rewards-wardrobe", scale: 2) {
                let cell: (String, MiloStyle, Bool) -> AnyView = { name, style, backdrop in
                    AnyView(VStack(spacing: 4) {
                        MiloAvatarView(state: .happy, size: backdrop ? 70 : 90, style: style, showsBackdrop: backdrop, animated: false)
                            .frame(width: 120, height: 120)
                        Text(name).font(.system(size: 12, weight: .semibold, design: .rounded))
                    })
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack { ForEach(Self.newHats, id: \.self) { cell($0, MiloStyle(hatID: $0), false) } }
                    HStack { ForEach(Self.newAccessories, id: \.self) { cell($0, MiloStyle(accessoryID: $0), false) } }
                    HStack {
                        ForEach(Self.newShoes, id: \.self) { cell($0, MiloStyle(shoesID: $0), false) }
                        ForEach(Self.newDecorations, id: \.self) { cell($0, MiloStyle(decorationID: $0), false) }
                    }
                    HStack { ForEach(Self.newBackdrops, id: \.self) { cell($0, MiloStyle(backgroundID: $0), true) } }
                }
                .padding(24)
                .background(Color(red: 0.98, green: 0.96, blue: 0.9))
            }
        }
    }
#endif
