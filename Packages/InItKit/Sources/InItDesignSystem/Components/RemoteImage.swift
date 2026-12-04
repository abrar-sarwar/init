import SwiftUI

/// Image loader that works for file and https URLs, with a themed placeholder.
public struct RemoteImage: View {
    private let url: URL?
    private let contentMode: ContentMode
    @Environment(\.colors) private var colors
    @Environment(\.pictureURLResolver) private var resolver
    @State private var resolved: URL?

    public init(url: URL?, contentMode: ContentMode = .fill) {
        self.url = url
        self.contentMode = contentMode
    }

    public var body: some View {
        AsyncImage(url: resolver.isIdentity ? url : resolved) { phase in
            switch phase {
            case let .success(image):
                image.resizable().aspectRatio(contentMode: contentMode)
            case .failure:
                colors.surfaceTinted.overlay(Image(systemName: "photo").foregroundStyle(colors.textTertiary))
            case .empty:
                colors.surfaceTinted
            @unknown default:
                colors.surfaceTinted
            }
        }
        .modifier(ResolvedPictureURL(url: url, resolved: $resolved))
    }
}
