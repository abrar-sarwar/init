import InItCore
import InItDesignSystem
import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

/// The one way a circle's picture is drawn anywhere in InIt. Picks the right art for the
/// circle's identity (default pea pod, uploaded photo, custom emblem or initials), shows a calm
/// placeholder while a photo loads, and falls back to the default emblem if the photo is
/// missing or unreadable. It never shows an emoji. It does not draw members: the living pod is
/// a different thing (`PodView`).
public struct CircleAvatar: View {
    public enum Size: CGFloat, Sendable {
        case tiny = 22
        case small = 32
        case row = 44
        case medium = 56
        case large = 72
        case hero = 96
    }

    private let identity: CircleIdentity
    private let name: String
    private let side: CGFloat
    private let showsRing: Bool
    @Environment(\.colors) private var colors

    public init(_ circle: InItCore.Circle, size: Size = .row, showsRing: Bool = true) {
        self.init(identity: circle.resolvedIdentity, name: circle.name, side: size.rawValue, showsRing: showsRing)
    }

    public init(identity: CircleIdentity, name: String, size: Size = .row, showsRing: Bool = true) {
        self.init(identity: identity, name: name, side: size.rawValue, showsRing: showsRing)
    }

    public init(identity: CircleIdentity, name: String, side: CGFloat, showsRing: Bool = true) {
        self.identity = identity.normalized
        self.name = name
        self.side = side
        self.showsRing = showsRing
    }

    public var body: some View {
        art
            .frame(width: side, height: side)
            .clipShape(Circle())
            .overlay {
                if showsRing {
                    Circle().strokeBorder(colors.border, lineWidth: InItDesignSystem.Size.hairline)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name) picture")
            .accessibilityIdentifier("circle.avatar")
    }

    @ViewBuilder private var art: some View {
        switch identity.kind {
        case .default:
            DefaultCircleArtView()
        case .image:
            if let url = identity.imageURL {
                CircleImageView(url: url, fallback: DefaultCircleArtView())
            } else {
                DefaultCircleArtView()
            }
        case .emblem:
            CircleEmblemArtView(
                emblemID: CircleEmblemCatalog.emblem(id: identity.emblemID).id,
                background: CircleColors.color(CircleEmblemCatalog.background(id: identity.backgroundColorID)),
                foreground: CircleColors.color(CircleEmblemCatalog.foreground(id: identity.foregroundColorID)),
                patternID: identity.patternID
            )
        case .initials:
            CircleInitialsArtView(
                text: identity.displayInitials(for: name),
                background: CircleColors.color(CircleEmblemCatalog.background(id: identity.backgroundColorID)),
                foreground: CircleColors.color(CircleEmblemCatalog.foreground(id: identity.foregroundColorID)),
                patternID: identity.patternID
            )
        }
    }
}

enum CircleColors {
    static func color(_ option: CircleColorOption) -> Color {
        ColorValue(hex: UInt32(option.hex, radix: 16) ?? 0x1F4D36).color
    }
}

// MARK: - Image loading with cache

/// Decoded circle pictures, shared by every avatar on screen. Evicts under memory pressure.
@MainActor
enum CircleImageCache {
    #if canImport(UIKit)
        private static let cache: NSCache<NSURL, UIImage> = {
            let cache = NSCache<NSURL, UIImage>()
            cache.countLimit = 120
            return cache
        }()

        static func image(for url: URL) -> UIImage? {
            cache.object(forKey: url as NSURL)
        }

        static func store(_ image: UIImage, for url: URL) {
            cache.setObject(image, forKey: url as NSURL)
        }

        static func evict(_ url: URL) {
            cache.removeObject(forKey: url as NSURL)
        }
    #endif
}

#if canImport(UIKit)
    private func loadCircleImage(_ url: URL) async -> UIImage? {
        let data: Data? = if url.isFileURL {
            try? Data(contentsOf: url)
        } else {
            try? await URLSession.shared.data(from: url).0
        }
        guard let data, CircleImagePolicy.sniff(data) != nil || UIImage(data: data) != nil else { return nil }
        return UIImage(data: data)
    }
#endif

struct CircleImageView<Fallback: View>: View {
    let url: URL
    let fallback: Fallback
    @Environment(\.colors) private var colors

    #if canImport(UIKit)
        private enum Phase { case loading, loaded(UIImage), failed }
        @State private var phase: Phase

        init(url: URL, fallback: Fallback) {
            self.url = url
            self.fallback = fallback
            // A cached picture is there on the first frame, which also lets image export see it.
            _phase = State(initialValue: CircleImageCache.image(for: url).map(Phase.loaded) ?? .loading)
        }
    #else
        init(url: URL, fallback: Fallback) {
            self.url = url
            self.fallback = fallback
        }
    #endif

    var body: some View {
        #if canImport(UIKit)
            Group {
                switch phase {
                case let .loaded(image):
                    Image(uiImage: image).resizable().scaledToFill()
                case .loading:
                    colors.surfaceTinted
                case .failed:
                    fallback
                }
            }
            .task(id: url) {
                if let cached = CircleImageCache.image(for: url) {
                    phase = .loaded(cached)
                    return
                }
                phase = .loading
                if let image = await loadCircleImage(url) {
                    CircleImageCache.store(image, for: url)
                    phase = .loaded(image)
                } else {
                    phase = .failed
                }
            }
        #else
            fallback
        #endif
    }
}
