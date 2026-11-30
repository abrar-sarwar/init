import Foundation
#if canImport(UIKit)
    import UIKit
#endif

/// Downscales and re-encodes picked images so avatars/banners stay small. UIKit-only.
public enum ImageDownscaler {
    public static func jpegData(from data: Data, maxDimension: CGFloat, quality: CGFloat = 0.85) -> Data? {
        #if canImport(UIKit)
            guard let image = UIImage(data: data) else { return nil }
            let scale = min(1, maxDimension / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let renderer = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat.default()
                f.scale = 1
                return f
            }())
            let scaled = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            return scaled.jpegData(compressionQuality: quality)
        #else
            return data
        #endif
    }
}
