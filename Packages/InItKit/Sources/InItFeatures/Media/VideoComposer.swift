import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import InItDesignSystem
#if canImport(UIKit)
    import UIKit
#endif

/// One full-screen card in a rendered video.
public struct VideoScene: Sendable, Hashable {
    /// The large symbol above the title, from the icon registry.
    public var icon: InItIcon?
    public var title: String
    public var subtitle: String
    public var top: ColorValue
    public var bottom: ColorValue
    public var duration: Double
    /// Optional progress bar animated from the first value to the second over the scene.
    public var progress: ClosedRange<Double>?
    public var lightText: Bool

    public init(
        icon: InItIcon? = nil,
        title: String,
        subtitle: String = "",
        top: ColorValue,
        bottom: ColorValue,
        duration: Double = 2,
        progress: ClosedRange<Double>? = nil,
        lightText: Bool = false
    ) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.top = top
        self.bottom = bottom
        self.duration = duration
        self.progress = progress
        self.lightText = lightText
    }
}

public enum VideoComposerError: Error, Sendable {
    case cannotStart
    case encodingFailed
}

/// Renders scenes to an H.264 MP4 entirely on the device: Core Graphics and Core Text into pixel
/// buffers, AVAssetWriter to encode. No network, no third-party service, no audio (so there is no
/// music to license). Used for sample clips and for recap exports.
public enum VideoComposer {
    public static let portrait = CGSize(width: 540, height: 960)

    public static func render(
        scenes: [VideoScene],
        to url: URL,
        size: CGSize = portrait,
        framesPerSecond: Int32 = 24,
        watermark: String = "init"
    ) async throws {
        guard !scenes.isEmpty else { throw VideoComposerError.cannotStart }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_400_000],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        guard writer.canAdd(input) else { throw VideoComposerError.cannotStart }
        writer.add(input)
        guard writer.startWriting() else { throw VideoComposerError.cannotStart }
        writer.startSession(atSourceTime: .zero)

        var frame: Int64 = 0
        for scene in scenes {
            let count = max(1, Int((scene.duration * Double(framesPerSecond)).rounded()))
            for index in 0 ..< count {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(for: .milliseconds(4))
                }
                guard let pool = adaptor.pixelBufferPool else { throw VideoComposerError.encodingFailed }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                guard let buffer else { throw VideoComposerError.encodingFailed }
                draw(scene, t: count > 1 ? Double(index) / Double(count - 1) : 1, into: buffer, size: size, watermark: watermark)
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: frame, timescale: framesPerSecond)) else {
                    throw VideoComposerError.encodingFailed
                }
                frame += 1
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: frame, timescale: framesPerSecond))
        await writer.finishWriting()
        guard writer.status == .completed else { throw VideoComposerError.encodingFailed }
    }

    // MARK: Drawing

    private static func cg(_ value: ColorValue, alpha: Double? = nil) -> CGColor {
        CGColor(srgbRed: value.red, green: value.green, blue: value.blue, alpha: alpha ?? value.opacity)
    }

    static func draw(_ scene: VideoScene, t: Double, into buffer: CVPixelBuffer, size: CGSize, watermark: String) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        draw(scene, t: t, in: context, size: size, watermark: watermark)
    }

    /// Draws one frame. Origin is bottom-left, as Core Text expects.
    public static func draw(_ scene: VideoScene, t: Double, in context: CGContext, size: CGSize, watermark: String) {
        let width = size.width
        let height = size.height
        let colors = [cg(scene.bottom), cg(scene.top)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
            // The gradient leans a little over the scene so even a still card has life.
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: width * (0.1 + 0.2 * t), y: 0),
                end: CGPoint(x: width * (0.9 - 0.2 * t), y: height),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        let ink = scene.lightText ? ColorValue(hex: 0xFFFFFF) : ColorValue(hex: 0x1F3326)
        // Soft drifting shapes.
        context.setFillColor(cg(ColorValue(hex: 0xFFFFFF), alpha: 0.14))
        context.fillEllipse(in: CGRect(x: width * (0.55 + 0.08 * t), y: height * 0.68, width: width * 0.7, height: width * 0.7))
        context.fillEllipse(in: CGRect(x: -width * (0.25 - 0.06 * t), y: height * 0.08, width: width * 0.6, height: width * 0.6))

        // Content eases in over the first part of the scene.
        let appear = min(1, t / 0.25)
        let lift = (1 - appear) * 24
        context.setAlpha(appear)
        if let icon = scene.icon {
            symbol(icon, pointSize: 120, color: ink, in: CGRect(x: 0, y: height * 0.56 - lift, width: width, height: 190), context: context)
        }
        text(
            scene.title,
            size: 54,
            weight: .bold,
            color: ink,
            in: CGRect(x: 40, y: height * 0.34 - lift, width: width - 80, height: 200),
            context: context
        )
        if !scene.subtitle.isEmpty {
            text(
                scene.subtitle, size: 30, weight: .medium, color: ink.withOpacity(0.82),
                in: CGRect(x: 48, y: height * 0.2 - lift, width: width - 96, height: 130), context: context
            )
        }
        if let progress = scene.progress {
            let value = progress.lowerBound + (progress.upperBound - progress.lowerBound) * t
            let track = CGRect(x: 70, y: height * 0.15, width: width - 140, height: 18)
            context.setFillColor(cg(ink, alpha: 0.18))
            context.addPath(CGPath(roundedRect: track, cornerWidth: 9, cornerHeight: 9, transform: nil))
            context.fillPath()
            let fill = CGRect(x: track.minX, y: track.minY, width: max(18, track.width * min(1, max(0, value))), height: track.height)
            context.setFillColor(cg(ink, alpha: 0.9))
            context.addPath(CGPath(roundedRect: fill, cornerWidth: 9, cornerHeight: 9, transform: nil))
            context.fillPath()
        }
        context.setAlpha(1)
        text(
            watermark,
            size: 24,
            weight: .bold,
            color: ink.withOpacity(0.7),
            in: CGRect(x: 0, y: 38, width: width, height: 40),
            context: context
        )
    }

    enum Weight { case regular, medium, bold }

    /// A registered SF Symbol, centred in a rect and filled with one colour. Symbols are only
    /// available through UIKit here; elsewhere (the macOS test host) the scene is drawn without one.
    static func symbol(_ icon: InItIcon, pointSize: CGFloat, color: ColorValue, in rect: CGRect, context: CGContext) {
        #if canImport(UIKit)
            let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            guard let image = UIImage(systemName: icon.systemName, withConfiguration: configuration)?
                .withTintColor(UIColor(cgColor: cg(color)), renderingMode: .alwaysOriginal)
            else { return }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            guard let bitmap = UIGraphicsImageRenderer(size: image.size, format: format).image(actions: { _ in
                image.draw(at: .zero)
            }).cgImage else { return }
            let fitted = min(1, rect.width / image.size.width, rect.height / image.size.height)
            let drawn = CGSize(width: image.size.width * fitted, height: image.size.height * fitted)
            // Core Graphics draws a CGImage upright in this bottom-left-origin context.
            context.draw(bitmap, in: CGRect(
                x: rect.midX - drawn.width / 2,
                y: rect.midY - drawn.height / 2,
                width: drawn.width,
                height: drawn.height
            ))
        #endif
    }

    /// Centred, wrapped text in a rect using Core Text (available on every Apple platform).
    static func text(_ string: String, size: CGFloat, weight: Weight, color: ColorValue, in rect: CGRect, context: CGContext) {
        let base = CTFontCreateUIFontForLanguage(weight == .bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        var alignment = CTTextAlignment.center
        var lineBreak = CTLineBreakMode.byWordWrapping
        let style = withUnsafeBytes(of: &alignment) { alignmentBytes in
            withUnsafeBytes(of: &lineBreak) { breakBytes in
                CTParagraphStyleCreate([
                    CTParagraphStyleSetting(
                        spec: .alignment,
                        valueSize: MemoryLayout<CTTextAlignment>.size,
                        value: alignmentBytes.baseAddress!
                    ),
                    CTParagraphStyleSetting(
                        spec: .lineBreakMode,
                        valueSize: MemoryLayout<CTLineBreakMode>.size,
                        value: breakBytes.baseAddress!
                    ),
                ], 2)
            }
        }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): base,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): cg(color),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
        ]
        let attributed = NSAttributedString(string: string, attributes: attributes)
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        // Sit the text at the top of its rect: measure, then shrink the path to the measured height.
        let fitted = CTFramesetterSuggestFrameSizeWithConstraints(
            setter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: rect.width, height: rect.height),
            nil
        )
        let box = CGRect(
            x: rect.minX,
            y: rect.maxY - min(rect.height, ceil(fitted.height) + 4),
            width: rect.width,
            height: min(rect.height, ceil(fitted.height) + 4)
        )
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: box, transform: nil), nil)
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
    }
}

/// ⚠️ SAMPLE CLIPS ⚠️ The made-up videos behind development reels, rendered on first use and cached.
/// Each one says "sample clip" on screen.
public enum SampleClips {
    public static func scenes(for clipID: String) -> [VideoScene] {
        let cream = ColorValue(hex: 0xF7F4EA)
        switch clipID {
        case "guitar":
            return [
                VideoScene(
                    icon: .guitar,
                    title: "Day 1 of guitar",
                    subtitle: "Fingers hurt. Three chords.",
                    top: ColorValue(hex: 0xCFC0F0),
                    bottom: ColorValue(hex: 0x9A84D6),
                    progress: 0 ... 0.04
                ),
                VideoScene(
                    icon: .musicNotes,
                    title: "Day 12",
                    subtitle: "First full song, slowly.",
                    top: ColorValue(hex: 0xF0A9C0),
                    bottom: ColorValue(hex: 0xCFC0F0),
                    progress: 0.04 ... 0.4
                ),
                VideoScene(
                    icon: .celebration,
                    title: "Day 30",
                    subtitle: "15 minutes a day did this.",
                    top: ColorValue(hex: 0xF6E3A1),
                    bottom: ColorValue(hex: 0xF0A9C0),
                    progress: 0.4 ... 1
                ),
            ]
        case "coding":
            return [
                VideoScene(
                    icon: .laptop,
                    title: "Building in public",
                    subtitle: "One small feature a day.",
                    top: ColorValue(hex: 0x223028),
                    bottom: ColorValue(hex: 0x111A14),
                    lightText: true
                ),
                VideoScene(
                    icon: .timer,
                    title: "25 minute focus blocks",
                    subtitle: "Timer on. Phone away.",
                    top: ColorValue(hex: 0x2E4634),
                    bottom: ColorValue(hex: 0x1A261E),
                    progress: 0 ... 0.7,
                    lightText: true
                ),
                VideoScene(
                    icon: .launch,
                    title: "Shipped",
                    subtitle: "Day 30: it's live.",
                    top: ColorValue(hex: 0x6FA06E),
                    bottom: ColorValue(hex: 0x2E4634),
                    progress: 0.7 ... 1,
                    lightText: true
                ),
            ]
        case "reading":
            return [
                VideoScene(
                    icon: .books,
                    title: "20 pages before bed",
                    subtitle: "Instead of scrolling.",
                    top: ColorValue(hex: 0xF7C4A5),
                    bottom: ColorValue(hex: 0xE2926E)
                ),
                VideoScene(
                    icon: .night,
                    title: "Week three",
                    subtitle: "Two books down.",
                    top: ColorValue(hex: 0xF6E3A1),
                    bottom: ColorValue(hex: 0xF7C4A5),
                    progress: 0.2 ... 0.6
                ),
            ]
        case "running":
            return [
                VideoScene(
                    icon: .running,
                    title: "Couch to 5K",
                    subtitle: "Week 1: run 60s, walk 90s.",
                    top: ColorValue(hex: 0xA9D8E6),
                    bottom: ColorValue(hex: 0x5FA8BE)
                ),
                VideoScene(
                    icon: .sunrise,
                    title: "Week 5",
                    subtitle: "Twenty minutes without stopping.",
                    top: ColorValue(hex: 0xD6E6D1),
                    bottom: ColorValue(hex: 0xA9D8E6),
                    progress: 0.3 ... 0.75
                ),
            ]
        case "sketch":
            return [
                VideoScene(
                    icon: .pencil,
                    title: "One sketch a day",
                    subtitle: "Bad drawings count.",
                    top: cream,
                    bottom: ColorValue(hex: 0xD6E6D1)
                ),
                VideoScene(
                    icon: .palette,
                    title: "Sketch 40",
                    subtitle: "Same mug, forty days apart.",
                    top: ColorValue(hex: 0xF0A9C0),
                    bottom: cream,
                    progress: 0.5 ... 0.9
                ),
            ]
        case "studio":
            return [
                VideoScene(
                    icon: .film,
                    title: "Sample clip",
                    subtitle: "A stand-in for a video from your library.",
                    top: ColorValue(hex: 0xA9D1A6),
                    bottom: ColorValue(hex: 0x6FA06E)
                ),
                VideoScene(
                    icon: .sprout,
                    title: "Small steps",
                    subtitle: "Showing up is the whole trick.",
                    top: ColorValue(hex: 0xD6E6D1),
                    bottom: ColorValue(hex: 0xA9D1A6),
                    progress: 0 ... 1
                ),
            ]
        default:
            return [VideoScene(
                icon: .sprout,
                title: "InIt",
                subtitle: "We're in it together.",
                top: cream,
                bottom: ColorValue(hex: 0xD6E6D1)
            )]
        }
    }

    public static var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        // Versioned: clips rendered before the icon registry drew emoji and are rendered again.
        return base.appendingPathComponent("InIt/sample-clips-v2", isDirectory: true)
    }

    /// The clip's file, rendering it first if this is the first time it's needed.
    public static func url(for clipID: String) async throws -> URL {
        let safe = clipID.filter { $0.isLetter || $0.isNumber }
        let url = directory.appendingPathComponent("\(safe)-v1.mp4")
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        // Render beside the final path and move into place, so a half-written file is never played.
        let partial = directory.appendingPathComponent("\(safe)-\(UUID().uuidString.prefix(6)).partial.mp4")
        try await VideoComposer.render(scenes: scenes(for: clipID), to: partial, watermark: "init · sample clip")
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.moveItem(at: partial, to: url)
        } else {
            try? FileManager.default.removeItem(at: partial)
        }
        return url
    }
}
