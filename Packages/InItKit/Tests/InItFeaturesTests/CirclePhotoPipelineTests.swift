import Foundation
import InItCore
import Testing
@testable import InItFeatures
#if canImport(UIKit)
    import ImageIO
    import UIKit
    import UniformTypeIdentifiers
#endif

/// A media store that can be told to fail, to exercise retry.
private actor FlakyMedia: MediaRepository {
    private(set) var stored: [URL] = []
    private(set) var deleted: [URL] = []
    private var fails = true

    func setFails(_ value: Bool) {
        fails = value
    }

    func store(_ data: Data, kind _: MediaKind, fileExtension _: String, ownerID _: UserID) async throws -> URL {
        if fails {
            throw MediaError.storageFailed
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        try data.write(to: url)
        stored.append(url)
        return url
    }

    func delete(_ url: URL) async {
        deleted.append(url)
    }
}

#if canImport(UIKit)
    /// A JPEG that carries GPS and camera metadata, like a real photo.
    private func photoWithLocation(width: Int = 1600, height: Int = 1200) throws -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        let image = renderer.image { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height / 2))
        }
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 37.7749, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 122.4194, kCGImagePropertyGPSLongitudeRef: "W",
            ],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "secret"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone"],
        ]
        try CGImageDestinationAddImage(destination, #require(image.cgImage), properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @MainActor
    @Suite("Circle photo pipeline")
    struct CirclePhotoPipelineTests {
        @Test("the source photo really has location metadata (test sanity)")
        func fixtureHasGPS() throws {
            let data = try photoWithLocation()
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            #expect(props[kCGImagePropertyGPSDictionary] != nil)
        }

        @Test("output is a 512 px JPEG, small, and carries no location or camera metadata")
        func stripsMetadata() throws {
            let output = try CircleImagePipeline.prepare(data: photoWithLocation(), crop: .identity)
            #expect(CircleImagePolicy.sniff(output) == .jpeg)
            #expect(output.count <= CircleImagePolicy.maxUploadBytes)
            let source = try #require(CGImageSourceCreateWithData(output as CFData, nil))
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            #expect(props[kCGImagePropertyGPSDictionary] == nil)
            #expect((props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake] == nil)
            #expect((props[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifUserComment] == nil)
            #expect(props[kCGImagePropertyPixelWidth] as? Int == CircleImagePolicy.outputDimension)
            #expect(props[kCGImagePropertyPixelHeight] as? Int == CircleImagePolicy.outputDimension)
        }

        @Test("zoom and position choose what is kept")
        func cropSelectsRegion() throws {
            // Left half green, top-right orange. Zoomed into the top-right it must be mostly orange.
            let data = try photoWithLocation(width: 1200, height: 1200)
            let image = try CircleImagePipeline.workingImage(from: data)
            let zoomedRight = try CircleImagePipeline.prepare(image: image, crop: CircleCrop(zoom: 4, offsetX: -1.4, offsetY: 1.4))
            let pixel = try #require(UIImage(data: zoomedRight)?.cgImage)
            let provider = try #require(pixel.dataProvider?.data)
            let bytes = CFDataGetBytePtr(provider)
            let bytesPerPixel = pixel.bitsPerPixel / 8
            let center = (pixel.height / 2) * pixel.bytesPerRow + (pixel.width / 2) * bytesPerPixel
            let red = Int(bytes?[center] ?? 0), green = Int(bytes?[center + 1] ?? 0)
            #expect(red > green, "the centre should be the orange quadrant")
        }

        @Test("non-image bytes and oversized input are refused before decoding")
        func refusesBadInput() {
            #expect(throws: CircleImageError.unsupportedType) { try CircleImagePipeline.workingImage(from: Data("hello".utf8)) }
            var huge = Data([0xFF, 0xD8, 0xFF])
            huge.append(Data(count: CircleImagePolicy.maxInputBytes))
            #expect(throws: CircleImageError.tooLarge(limitBytes: CircleImagePolicy.maxInputBytes)) {
                try CircleImagePipeline.workingImage(from: huge)
            }
        }

        @Test("a failed upload keeps the cropped picture, retry succeeds, and the circle is unchanged until then")
        func uploadFailureAndRetry() async throws {
            let media = FlakyMedia()
            let vm = CircleIdentityEditorViewModel(
                identity: .default,
                circleName: "Crew",
                circleID: CircleID(),
                media: media,
                ownerID: UserID()
            )
            try vm.receivePhoto(photoWithLocation())
            #expect(vm.isCropping)
            await vm.commitCrop(.identity)
            #expect(vm.uploadState == .failed("Couldn't save the file."))
            #expect(vm.identity.kind == .default, "nothing changes on a failed upload")
            await media.setFails(false)
            await vm.retryUpload()
            #expect(vm.uploadState == .idle)
            #expect(vm.identity.kind == .image)
            #expect(vm.identity.imageURL != nil)
            #expect(vm.identity.imageStoragePath?.hasSuffix(".jpg") == true)
        }

        @Test("replacing a photo deletes the unused upload; cancelling deletes this session's uploads")
        func replacementCleanup() async throws {
            let media = FlakyMedia()
            await media.setFails(false)
            let vm = CircleIdentityEditorViewModel(identity: .default, circleName: "Crew", circleID: nil, media: media, ownerID: UserID())
            try vm.receivePhoto(photoWithLocation())
            await vm.commitCrop(.identity)
            let first = try #require(vm.identity.imageURL)
            try vm.receivePhoto(photoWithLocation())
            await vm.commitCrop(CircleCrop(zoom: 2))
            let second = try #require(vm.identity.imageURL)
            #expect(first != second, "a new file name means caches never show the old picture")
            let kept = await vm.finish()
            #expect(kept.imageURL == second)
            #expect(await media.deleted.contains(first))
            #expect(await !media.deleted.contains(second))
        }

        @Test("removing the photo restores the default and cancelling removes what was uploaded")
        func removeAndCancel() async throws {
            let media = FlakyMedia()
            await media.setFails(false)
            let vm = CircleIdentityEditorViewModel(identity: .default, circleName: "Crew", circleID: nil, media: media, ownerID: UserID())
            try vm.receivePhoto(photoWithLocation())
            await vm.commitCrop(.identity)
            let url = try #require(vm.identity.imageURL)
            vm.removeImage()
            #expect(vm.identity == .default)
            await vm.discard()
            #expect(await media.deleted.contains(url))
        }
    }
#endif
