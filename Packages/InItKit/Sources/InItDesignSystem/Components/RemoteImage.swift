import SwiftUI

/// Image loader that works for file and https URLs, with a themed placeholder.
public struct RemoteImage: View {
    private let url: URL?
    private let contentMode: ContentMode
    /// A profile banner: loaded through the app's `PictureURLResolver` (signed link or device copy; nothing for a
    /// URL that isn't a profile picture). Other images (circles, clips) load as they are.
    private let resolvesProfilePicture: Bool
    @Environment(\.colors) private var colors
    @Environment(\.pictureURLResolver) private var resolver
    @State private var resolved: URL?

    public init(url: URL?, contentMode: ContentMode = .fill, resolvesProfilePicture: Bool = false) {
        self.url = url
        self.contentMode = contentMode
        self.resolvesProfilePicture = resolvesProfilePicture
    }

    private var resolves: Bool {
        resolvesProfilePicture && !resolver.isIdentity
    }

    public var body: some View {
        AsyncImage(url: resolves ? resolved : url) { phase in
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
        .modifier(ResolvedPictureURL(url: resolvesProfilePicture ? url : nil, resolved: $resolved))
    }
}
