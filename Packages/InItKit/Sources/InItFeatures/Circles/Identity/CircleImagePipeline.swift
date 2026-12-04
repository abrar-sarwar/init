import Foundation
import InItCore
#if canImport(UIKit)
    import UIKit
#endif

/// Turns a picked or captured photo into the small square JPEG that is stored for a circle.
///
/// Everything is redrawn into a fresh bitmap, so EXIF, GPS location, camera details and any other
/// metadata in the original never reach storage. Output is 512 × 512, at most `targetBytes`
/// where quality allows, and always under the server's `CircleImagePolicy.maxUploadBytes`.
public enum CircleImagePipeline {
    public static let targetBytes = 300 * 1024
    /// Source photos are shrunk to this longest side before cropping so memory stays bounded.
    static let workingDimension: CGFloat = 2048

    #if canImport(UIKit)
        /// The picked photo, upright, at a bounded size. Used for the crop screen and for rendering.
        public static func workingImage(from data: Data) throws -> UIImage {
            try CircleImagePolicy.validateInput(data)
            guard let source = UIImage(data: data), source.size.width > 0, source.size.height > 0 else {
                throw CircleImageError.unsupportedType
            }
            let longest = max(source.size.width, source.size.height)
            let scale = min(1, workingDimension / longest)
            let size = CGSize(width: (source.size.width * scale).rounded(), height: (source.size.height * scale).rounded())
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            format.opaque = true
            // Drawing applies the photo's orientation and drops all metadata.
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                source.draw(in: CGRect(origin: .zero, size: size))
            }
        }

        public static func prepare(data: Data, crop: CircleCrop) throws -> Data {
            try prepare(image: workingImage(from: data), crop: crop)
        }

        public static func prepare(image: UIImage, crop: CircleCrop) throws -> Data {
            let rect = crop.photoCrop.sourceRect(imageWidth: Double(image.size.width), imageHeight: Double(image.size.height))
            let output = CircleImagePolicy.outputDimension
            let result = try render(image: image, rect: rect, pixelWidth: output, pixelHeight: output, targetBytes: targetBytes)
            try CircleImagePolicy.validateUpload(result)
            return result
        }

        /// Draws `rect` of `image` into a fresh opaque bitmap of the given pixel size (no metadata survives), then
        /// encodes JPEG, lowering quality step by step until it is at most `targetBytes` or quality reaches 0.46.
        static func render(
            image: UIImage,
            rect: PhotoCrop.Rect,
            pixelWidth: Int,
            pixelHeight: Int,
            targetBytes: Int
        ) throws -> Data {
            guard rect.width > 0, rect.height > 0 else { throw CircleImageError.empty }
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            format.opaque = true
            let scaleX = CGFloat(pixelWidth) / rect.width
            let scaleY = CGFloat(pixelHeight) / rect.height
            let size = CGSize(width: pixelWidth, height: pixelHeight)
            let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(
                    x: -rect.x * scaleX,
                    y: -rect.y * scaleY,
                    width: image.size.width * scaleX,
                    height: image.size.height * scaleY
                ))
            }
            var quality: CGFloat = 0.86
            var best = rendered.jpegData(compressionQuality: quality)
            while let current = best, current.count > targetBytes, quality > 0.45 {
                quality -= 0.1
                best = rendered.jpegData(compressionQuality: quality)
            }
            guard let result = best else { throw CircleImageError.empty }
            return result
        }
    #endif
}
