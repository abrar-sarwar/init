import SwiftUI

/// A person's picture, or their initials on a flat pea-green disc when they haven't chosen one.
/// A person's Milo never replaces this: the photo is theirs to set.
public struct Avatar: View {
    private let initials: String
    private let url: URL?
    private let size: CGFloat
    @Environment(\.colors) private var colors
    @Environment(\.pictureURLResolver) private var resolver
    @State private var resolved: URL?

    public init(initials: String, url: URL? = nil, size: CGFloat = 44) {
        self.initials = initials
        self.url = url
        self.size = size
    }

    public var body: some View {
        ZStack {
            if let url = resolver.isIdentity ? url : resolved {
                // A picture that can't be loaded (moved, deleted, offline) falls back to the initials, never to a
                // broken-image glyph.
                AsyncImage(url: url) { phase in
                    switch phase {
                    case let .success(image):
                        image.resizable().aspectRatio(contentMode: .fill)
                    case .failure:
                        placeholder
                    default:
                        colors.surfaceTinted
                    }
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
            } else {
                placeholder
            }
        }
        .overlay(Circle().strokeBorder(colors.surface, lineWidth: 2))
        .modifier(ResolvedPictureURL(url: url, resolved: $resolved))
        .accessibilityLabel("Profile picture")
    }

    private var placeholder: some View {
        Text(initials)
            .font(.system(size: size * 0.38, weight: .heavy, design: .rounded))
            .foregroundStyle(colors.textOnSelected)
            .frame(width: size, height: size)
            .background(colors.selected, in: Circle())
    }
}

/// Decorative banner used when a profile or circle has no picture of its own. Flat colour blocks
/// with a few pea shapes, picked by a stable seed so each owner keeps the same one.
public struct Banner: View {
    private let seed: Int
    private let height: CGFloat
    @Environment(\.colors) private var colors

    public init(seed: Int, height: CGFloat = 140) {
        self.seed = seed
        self.height = height
    }

    /// A seed that stays the same for the same text on every launch and device. (`String.hashValue` is randomised per
    /// launch, so a banner seeded with it changed colour every time the app started.)
    public nonisolated static func seed(for text: String) -> Int {
        text.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFFFFFF }
    }

    public var body: some View {
        let index = abs(seed % 5)
        let grounds = [colors.highlightSoft, colors.butter, colors.sky, colors.lavender, colors.surfaceTinted]
        let peas = [colors.highlight, colors.coral, colors.accent, colors.highlight, colors.selected]
        GeometryReader { proxy in
            ZStack {
                grounds[index]
                PeaBodyShape().fill(peas[index].opacity(0.9))
                    .frame(width: height * 0.9, height: height * 0.84)
                    .position(x: proxy.size.width * 0.82, y: height * 0.74)
                PeaBodyShape().fill(peas[(index + 2) % 5].opacity(0.55))
                    .frame(width: height * 0.46, height: height * 0.42)
                    .position(x: proxy.size.width * 0.6, y: height * 0.14)
                PeaBodyShape().fill(colors.surface.opacity(0.5))
                    .frame(width: height * 0.3, height: height * 0.28)
                    .position(x: proxy.size.width * 0.16, y: height * 0.86)
            }
        }
        .frame(height: height)
        .clipped()
        .accessibilityHidden(true)
    }
}
