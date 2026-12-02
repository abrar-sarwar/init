import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    import AppKit

    /// Every profile frame and banner in the reward catalog has to be something the design system really draws: the
    /// picture with it differs from the plain one, in light and dark, small and large. Also writes a review sheet
    /// when `INIT_RENDER_DIR` names a folder.
    @Suite("Profile frames and banners are drawn", .serialized)
    @MainActor
    struct ProfileCosmeticsRenderTests {
        /// The ids in `RewardCatalog.standard` (a core-side test pins this list to the catalog).
        static let frames = ["profileframe:leaf", "profileframe:bloom", "profileframe:finisher", "profileframe:steadymonth"]
        static let banners = ["profilebanner:meadow", "profilebanner:grove", "profilebanner:podpower", "profilebanner:steadyweek"]
        static let palettes: [(String, Palette)] = [("light", .podLight), ("dark", .podDark)]

        static func png(_ palette: Palette, width: CGFloat = 220, height: CGFloat = 220, @ViewBuilder _ content: () -> some View) -> Data? {
            // Everything that could differ between two renders is pinned here: scale, appearance, animations. Renders are
            // synchronous and sequential (the suite is serialized and main-actor), so a result never depends on another
            // test's timing.
            let view = content()
                .frame(width: width, height: height)
                .background(Color.white)
                .environment(\.colors, ResolvedColors(palette: palette))
                .environment(\.colorScheme, .light)
                .environment(\.displayScale, 1)
                .transaction { $0.animation = nil }
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            renderer.isOpaque = true
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else {
                return nil
            }
            return bitmap.representation(using: .png, properties: [:])
        }

        @Test("A frame draws something the plain avatar does not, at list and header sizes, light and dark")
        func framesDraw() throws {
            for (name, palette) in Self.palettes {
                for size in [28.0, 44, 96] {
                    let plain = try #require(Self.png(palette) { FramedAvatar(initials: "AB", size: size) })
                    for id in Self.frames {
                        let framed = try #require(Self.png(palette) { FramedAvatar(initials: "AB", size: size, frameID: id) })
                        #expect(framed != plain, "\(id) draws nothing at \(Int(size)) pt (\(name))")
                    }
                }
            }
        }

        @Test("Frames differ from one another")
        func framesAreDistinct() throws {
            for (name, palette) in Self.palettes {
                var seen: [Data: String] = [:]
                for id in Self.frames {
                    let data = try #require(Self.png(palette) { FramedAvatar(initials: "AB", size: 96, frameID: id) })
                    #expect(seen[data] == nil, "\(id) looks like \(seen[data] ?? "") (\(name))")
                    seen[data] = id
                }
            }
        }

        @Test("An unknown or empty frame id leaves the plain avatar alone")
        func unknownFrameIsPlain() throws {
            // The first renders warm fonts and caches (and, under load, can land on a cold cache): the baseline is the
            // picture two consecutive renders agree on. The comparison below stays exact.
            var plain = try #require(Self.png(.podLight) { Avatar(initials: "AB", size: 64) })
            var settled = false
            for _ in 0 ..< 6 {
                let again = try #require(Self.png(.podLight) { Avatar(initials: "AB", size: 64) })
                if again == plain {
                    settled = true
                    break
                }
                plain = again
            }
            #expect(settled, "rendering is not deterministic")
            for id in [nil, "", "profileframe:nonsense", "profilebanner:meadow", "hat:crown", "leaf:extra"] as [String?] {
                let drawn = try #require(Self.png(.podLight) { FramedAvatar(initials: "AB", size: 64, frameID: id) })
                #expect(drawn == plain, "\(id ?? "nil") changed the avatar")
            }
        }

        @Test("A frame never changes its layout box, so list rows keep their height")
        func frameKeepsLayoutSize() {
            for style in ProfileFrameStyle.allCases {
                #expect(style.innerSize(for: 28) > 14 && style.innerSize(for: 28) < 28)
                #expect(style.innerSize(for: 96) > 56 && style.innerSize(for: 96) < 96)
            }
        }

        @Test("A banner draws something, light and dark, at phone and wide widths")
        func bannersDraw() throws {
            for (name, palette) in Self.palettes {
                for width in [320.0, 600] {
                    let height = width / 2.4
                    let blank = try #require(Self.png(palette, width: width, height: height) { Color.clear })
                    for id in Self.banners {
                        let drawn = try #require(Self.png(palette, width: width, height: height) { ProfileBannerView(rewardID: id) })
                        #expect(drawn != blank, "\(id) draws nothing at \(Int(width)) pt (\(name))")
                    }
                }
            }
        }

        @Test("Banners differ from one another, and unknown ids draw nothing")
        func bannersAreDistinct() throws {
            for (name, palette) in Self.palettes {
                var seen: [Data: String] = [:]
                for id in Self.banners {
                    let data = try #require(Self.png(palette, width: 320, height: 133) { ProfileBannerView(rewardID: id) })
                    #expect(seen[data] == nil, "\(id) looks like \(seen[data] ?? "") (\(name))")
                    seen[data] = id
                }
                let blank = try #require(Self.png(palette, width: 320, height: 133) { Color.clear })
                for id in [nil, "", "profilebanner:nonsense", "profileframe:leaf"] as [String?] {
                    let drawn = try #require(Self.png(palette, width: 320, height: 133) { ProfileBannerView(rewardID: id) })
                    #expect(drawn == blank, "\(id ?? "nil") drew a banner")
                }
            }
        }

        @Test("Cosmetics sheet", .enabled(if: RenderSheetTests.directory != nil))
        func sheet() {
            RenderSheetTests.render("profile-cosmetics", scale: 2) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Self.frames, id: \.self) { id in
                        HStack(spacing: 14) {
                            ForEach([28.0, 44, 64, 96], id: \.self) { FramedAvatar(initials: "AB", size: $0, frameID: id) }
                        }
                    }
                    ForEach(Self.banners, id: \.self) { ProfileBannerView(rewardID: $0).frame(width: 340) }
                    ZStack(alignment: .bottomLeading) {
                        ProfileBannerView(rewardID: Self.banners[0]).frame(width: 340)
                        FramedAvatar(initials: "AB", size: 96, frameID: Self.frames[1]).offset(x: 12, y: 30)
                    }
                    .padding(.bottom, 30)
                }
                .padding(20)
                .background(Color(red: 0.98, green: 0.96, blue: 0.9))
            }
        }
    }
#endif
