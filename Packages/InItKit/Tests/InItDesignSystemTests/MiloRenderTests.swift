import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

@Suite("Milo rendering")
@MainActor
struct MiloRenderTests {
    @Test("Every animation state has its own pose, and only lively poses loop")
    func poses() {
        let poses = MiloAnimationState.allCases.map { MiloPose($0) }
        #expect(Set(poses).count == MiloAnimationState.allCases.count)
        #expect(MiloAnimationState.allCases.count == 17)
        #expect(MiloPose(.celebrating).isLively)
        #expect(MiloPose(.waving).isLively)
        #expect(MiloPose(.walking).motion(at: 0.175, still: false).stride > 0.9)
        #expect(MiloPose(.walking).motion(at: 0.175, still: true).stride == 0)
        #expect(!MiloPose(.focused).isLively)
        #expect(MiloExpression.allCases.map(\.animationState) == [.happy, .thinking, .celebrating, .sleepy])
    }

    @Test("Unknown ids fall back to the default look instead of failing")
    func fallbacks() {
        let style = MiloStyle(colorID: "nope", outfitID: "nope", accessoryID: "nope", hatID: "nope", shoesID: "nope")
        #expect(style == MiloStyle.classic)
        #expect(MiloStyle(expressionID: "auto").resting == nil)
        #expect(MiloStyle(expressionID: "curious").resting == .curious)
    }

    #if canImport(AppKit)
        /// Draws every outfit, hat, accessory and state. Set INIT_RENDER_DIR to keep the PNGs for review.
        @Test("Every wardrobe piece and state renders to a non-empty image")
        func gallery() throws {
            let groups: [(String, [(String, MiloAnimationState, MiloStyle)])] = [
                ("outfits", MiloStyle.Outfit.allCases.map { ($0.rawValue, .happy, MiloStyle(outfitID: $0.rawValue)) }),
                ("states", MiloAnimationState.allCases.map { ($0.rawValue, $0, MiloStyle(colorID: "peach")) }),
                ("hats", MiloStyle.Hat.allCases.map { ($0.rawValue, .happy, MiloStyle(colorID: "lilac", hatID: $0.rawValue)) }),
                (
                    "accessories",
                    MiloStyle.Accessory.allCases.map { ($0.rawValue, .happy, MiloStyle(colorID: "sky", accessoryID: $0.rawValue)) }
                ),
                ("shoes", MiloStyle.Shoes.allCases.map { ($0.rawValue, .happy, MiloStyle(colorID: "butter", shoesID: $0.rawValue)) }),
                (
                    "backdrops",
                    MiloStyle.Backdrop.allCases.map { ($0.rawValue, .happy, MiloStyle(backgroundID: $0.rawValue)) }
                        + MiloStyle.Decoration.allCases
                        .map { ($0.rawValue, .happy, MiloStyle(colorID: "berry", decorationID: $0.rawValue)) }
                ),
            ]
            for (name, cells) in groups {
                let view = LazyVGrid(columns: Array(repeating: GridItem(.fixed(190)), count: 5), spacing: 16) {
                    ForEach(0 ..< cells.count, id: \.self) { index in
                        VStack(spacing: 8) {
                            MiloAvatarView(state: cells[index].1, size: 100, style: cells[index].2, showsBackdrop: true)
                                .frame(width: 170, height: 170)
                            Text(cells[index].0).font(.caption)
                        }
                    }
                }
                .padding(24)
                .frame(width: 1040)
                .background(Palette.matchaLight.background.color)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let image = try #require(renderer.nsImage)
                #expect(image.size.width > 0 && image.size.height > 0)
                if let dir = ProcessInfo.processInfo.environment["INIT_RENDER_DIR"],
                   let tiff = image.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                    try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("milo-\(name).png"))
                }
            }
        }
    #endif
}
