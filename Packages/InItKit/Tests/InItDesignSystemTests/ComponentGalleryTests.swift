import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

#if canImport(AppKit)
    /// Renders the shared components in light and dark. Set INIT_RENDER_DIR to keep the PNGs for review.
    @Suite("Component gallery")
    @MainActor
    struct ComponentGalleryTests {
        private func gallery() -> some View {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                HStack(alignment: .firstTextBaseline) {
                    Wordmark(size: 44)
                    Spacer()
                    StepDots(count: 8, current: 3)
                }
                HeroTitle("Small steps.\nReal growth.", eyebrow: "Sunday, November 29")
                MiloSays("One small step is enough to get started.", style: .classic)
                MiloSays(
                    "Look at us making progress!",
                    state: .excited,
                    style: MiloStyle(colorID: "peach", hatID: "beanie"),
                    emphasized: true
                )
                SectionHeader("Today", subtitle: "2 of 4 done", actionTitle: "See all") {}
                Card {
                    HStack(spacing: Spacing.md) {
                        IconBadge(systemImage: "figure.run", tint: .butter)
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text("Run 3 times a week").font(Typography.headline)
                            ProgressBar(progress: 0.66)
                            Text("2 / 3 runs · This week").font(Typography.footnote)
                        }
                        Button {} label: { Image(systemName: "plus") }.buttonStyle(RoundIconButtonStyle())
                    }
                }
                HStack(spacing: Spacing.sm) {
                    Card(style: .tinted) { Text("Tinted").font(Typography.bodyEmphasis) }
                    Card(style: .bold) { Text("Bold").font(Typography.bodyEmphasis) }
                    Card(style: .selected) { Text("Selected").font(Typography.bodyEmphasis) }
                }
                HStack(spacing: Spacing.sm) {
                    Chip("Fitness", systemImage: "figure.run")
                    Chip("Joined", tone: .selected)
                    Chip("Device", tone: .success)
                    Chip("3 in a row", tone: .warning)
                    Chip("Sponsored", tone: .info)
                }
                HStack(spacing: Spacing.sm) {
                    SelectableChip("Reading", systemImage: "books.vertical", isSelected: true) {}
                    SelectableChip("Music", systemImage: "music.note", isSelected: false) {}
                    ForEach(BadgeTint.allCases.prefix(5), id: \.self) { IconBadge(systemImage: "leaf", tint: $0, size: 36) }
                }
                Button("Let's grow") {}.buttonStyle(.inIt(.primary, fullWidth: true))
                HStack(spacing: Spacing.sm) {
                    Button("Secondary") {}.buttonStyle(.inItSecondary)
                    Button("Tertiary") {}.buttonStyle(.inItTertiary)
                    Button("Disabled") {}.buttonStyle(.inItPrimary).disabled(true)
                }
                EmptyState(
                    .garden,
                    title: "Something good starts here.",
                    message: "Pick one thing that matters to you.",
                    actionTitle: "Create a goal"
                ) {}
                Banner(seed: 3, height: 90).clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                FloatingTabBar(
                    items: [
                        TabBarItem(id: "today", title: "Today", icon: .symbol("sun.max")),
                        TabBarItem(id: "explore", title: "Explore", icon: .symbol("safari")),
                        TabBarItem(id: "milo", title: "Milo", icon: .pea),
                        TabBarItem(id: "circles", title: "Circles", icon: .symbol("person.3")),
                        TabBarItem(id: "profile", title: "Profile", icon: .symbol("person.crop.circle")),
                    ],
                    selection: .constant("milo")
                )
                .padding(.horizontal, -Spacing.lg)
            }
            .padding(Spacing.xl)
            .frame(width: 420)
        }

        @Test("Shared components render in light and dark", arguments: [false, true])
        func render(isDark: Bool) throws {
            let palette = Theme.matcha.palette(isDark: isDark)
            let view = gallery()
                .foregroundStyle(palette.textPrimary.color)
                .background(palette.background.color)
                .environment(\.colors, ResolvedColors(palette: palette))
                .environment(\.colorScheme, isDark ? .dark : .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try #require(renderer.nsImage)
            #expect(image.size.width > 0 && image.size.height > 0)
            if let dir = ProcessInfo.processInfo.environment["INIT_RENDER_DIR"],
               let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("components-\(isDark ? "dark" : "light").png"))
            }
        }
    }
#endif
