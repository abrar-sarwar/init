import SwiftUI

/// Turns a picture URL saved on a profile into one that loads now. A picture in a private bucket is saved with a
/// stable URL that needs a short-lived signed link (or the owner's copy on the device) to be shown; anything else is
/// shown as it is. Set once at the app's root; the default shows every URL as it is.
public struct PictureURLResolver: Sendable {
    private let resolve: (@Sendable (URL) async -> URL?)?

    public init(_ resolve: @escaping @Sendable (URL) async -> URL?) {
        self.resolve = resolve
    }

    private init() {
        resolve = nil
    }

    public static let identity = PictureURLResolver()

    /// Whether every URL is shown as it is (nothing to wait for).
    public var isIdentity: Bool {
        resolve == nil
    }

    public func callAsFunction(_ url: URL) async -> URL? {
        guard let resolve else { return url }
        return await resolve(url)
    }
}

private struct PictureURLResolverKey: EnvironmentKey {
    static let defaultValue = PictureURLResolver.identity
}

public extension EnvironmentValues {
    var pictureURLResolver: PictureURLResolver {
        get { self[PictureURLResolverKey.self] }
        set { self[PictureURLResolverKey.self] = newValue }
    }
}

/// The URL a picture view should load: `url` itself with the default resolver, otherwise what the resolver gives
/// (nothing while it is being worked out, or when the picture can't be shown).
struct ResolvedPictureURL: ViewModifier {
    let url: URL?
    @Binding var resolved: URL?
    @Environment(\.pictureURLResolver) private var resolver

    func body(content: Content) -> some View {
        content.task(id: url) {
            guard let url else {
                resolved = nil
                return
            }
            resolved = resolver.isIdentity ? url : await resolver(url)
        }
    }
}
