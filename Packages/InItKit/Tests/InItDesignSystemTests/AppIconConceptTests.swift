import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

#if canImport(AppKit)
    /// Provisional app-icon concepts, drawn with the same Milo and pod as the app.
    ///
    /// These are proposals for review only. Nothing here touches the asset catalog: the production
    /// icon changes when the founder approves one. Set INIT_RENDER_DIR to keep the PNGs.
    @Suite("App icon concepts")
    @MainActor
    struct AppIconConceptTests {
        private static let side: CGFloat = 512

        /// Three friends in one pod, on warm cream so the whole pod reads, back leaf included.
        private func podConcept(_ palette: Palette) -> some View {
            ZStack {
                palette.background.color
                Circle().fill(palette.highlightSoft.color).frame(width: Self.side * 0.92).offset(y: Self.side * 0.3)
                PodView(
                    members: [
                        PodMember(id: "a", name: "A", style: MiloStyle(colorID: "sky")),
                        PodMember(id: "b", name: "B", style: .classic),
                        PodMember(id: "c", name: "C", style: MiloStyle(colorID: "peach")),
                    ],
                    animated: false,
                    width: Self.side * 0.76,
                    maximumPeaSize: Self.side * 0.27
                )
                .offset(y: Self.side * 0.06)
            }
            .frame(width: Self.side, height: Self.side)
        }

        /// Milo alone, close up, on light pea: reads at the smallest sizes.
        private func faceConcept(_ palette: Palette) -> some View {
            ZStack {
                palette.highlightSoft.color
                MiloAvatarView(state: .happy, size: Self.side * 0.74, style: .classic, animated: false)
                    .offset(y: Self.side * 0.05)
            }
            .frame(width: Self.side, height: Self.side)
        }

        @Test("Both concepts render at icon size", arguments: ["pod", "face"])
        func render(name: String) throws {
            let palette = Theme.matcha.palette(isDark: false)
            let content = Group {
                if name == "pod" {
                    podConcept(palette)
                } else {
                    faceConcept(palette)
                }
            }
            .environment(\.colors, ResolvedColors(palette: palette))
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let image = try #require(renderer.nsImage)
            #expect(image.size.width == Self.side && image.size.height == Self.side)
            if let dir = ProcessInfo.processInfo.environment["INIT_RENDER_DIR"],
               let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("app-icon-concept-\(name).png"))
            }
        }
    }
#endif
