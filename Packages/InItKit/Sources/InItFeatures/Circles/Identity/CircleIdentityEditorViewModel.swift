import Foundation
import InItCore
import Observation
#if canImport(UIKit)
    import UIKit
#endif

/// Edits one circle's picture. Holds a draft; nothing is saved to the circle until the caller
/// takes `identity`, so cancelling leaves the circle untouched. Works for a circle that doesn't
/// exist yet (creation) and for an existing one (settings).
@MainActor
@Observable
public final class CircleIdentityEditorViewModel {
    public enum UploadState: Equatable, Sendable {
        case idle
        case uploading
        case failed(String)
    }

    public var kind: CircleIdentityKind
    public var emblemID: String
    public var backgroundColorID: String
    public var foregroundColorID: String
    public var patternID: String
    public var initialsText: String
    public private(set) var imageURL: URL?
    public private(set) var imageStoragePath: String?
    public private(set) var uploadState: UploadState = .idle
    public private(set) var message: String?
    /// A picked photo waiting in the crop screen.
    public private(set) var cropSource: Data?
    #if canImport(UIKit)
        public private(set) var cropImage: UIImage?
    #endif
    public var isCropping: Bool {
        get { cropSource != nil }
        set {
            if !newValue {
                cancelCrop()
            }
        }
    }

    public let circleName: String
    public let circleID: CircleID?
    private let original: CircleIdentity
    private let media: any MediaRepository
    private let ownerID: UserID
    /// Prepared bytes whose upload failed, kept for retry.
    private var pendingUpload: Data?
    /// Files uploaded during this session that the circle doesn't own yet.
    private var uploadedThisSession: [URL] = []

    public init(
        identity: CircleIdentity,
        circleName: String,
        circleID: CircleID?,
        media: any MediaRepository,
        ownerID: UserID
    ) {
        let identity = identity.normalized
        original = identity
        self.circleName = circleName
        self.circleID = circleID
        self.media = media
        self.ownerID = ownerID
        kind = identity.kind
        emblemID = CircleEmblemCatalog.emblem(id: identity.emblemID).id
        backgroundColorID = CircleEmblemCatalog.background(id: identity.backgroundColorID).id
        foregroundColorID = identity.foregroundColorID.map { CircleEmblemCatalog.foreground(id: $0).id } ?? "cream"
        patternID = identity.patternID ?? "none"
        initialsText = identity.initials ?? ""
        imageURL = identity.imageURL
        imageStoragePath = identity.imageStoragePath
    }

    public var hasImage: Bool {
        imageURL != nil
    }

    public var isUploading: Bool {
        uploadState == .uploading
    }

    public var canUseImage: Bool {
        hasImage && !isUploading
    }

    /// What the circle would look like right now.
    public var identity: CircleIdentity {
        switch kind {
        case .default:
            return .default
        case .image:
            return CircleIdentity(kind: .image, imageURL: imageURL, imageStoragePath: imageStoragePath).normalized
        case .emblem:
            return CircleIdentity(
                kind: .emblem,
                emblemID: emblemID,
                backgroundColorID: backgroundColorID,
                foregroundColorID: foregroundColorID,
                patternID: patternID == "none" ? nil : patternID
            )
        case .initials:
            let trimmed = String(initialsText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(3))
            return CircleIdentity(
                kind: .initials,
                backgroundColorID: backgroundColorID,
                foregroundColorID: foregroundColorID,
                patternID: patternID == "none" ? nil : patternID,
                initials: trimmed.isEmpty ? nil : trimmed
            )
        }
    }

    public var hasChanges: Bool {
        identity != original
    }

    // MARK: Choosing

    public func choose(_ newKind: CircleIdentityKind) {
        message = nil
        // "Photo" with none chosen yet shows the picker; the preview stays the pea pod until one is.
        kind = newKind
    }

    // MARK: Photos

    /// Takes bytes from the photo picker or camera and opens the crop screen.
    public func receivePhoto(_ data: Data) {
        do {
            try CircleImagePolicy.validateInput(data)
        } catch {
            message = (error as? CircleImageError)?.errorDescription ?? "That picture couldn't be read."
            return
        }
        #if canImport(UIKit)
            do {
                let image = try CircleImagePipeline.workingImage(from: data)
                cropImage = image
                cropSource = data
                message = nil
            } catch {
                message = (error as? CircleImageError)?.errorDescription ?? "That picture couldn't be read."
            }
        #endif
    }

    public func reportPickerFailure() {
        message = "That photo couldn't be loaded. Try another."
    }

    public func reposition() {
        #if canImport(UIKit)
            guard let url = imageURL, let data = try? Data(contentsOf: url) else {
                message = "That picture isn't available to reposition. Choose it again."
                return
            }
            // Only the 512-pixel crop is kept, so repositioning starts from that.
            receivePhoto(data)
        #endif
    }

    public func cancelCrop() {
        cropSource = nil
        #if canImport(UIKit)
            cropImage = nil
        #endif
    }

    /// Crops, compresses, strips metadata and stores the result.
    public func commitCrop(_ crop: CircleCrop) async {
        #if canImport(UIKit)
            guard let image = cropImage else { return }
            do {
                let prepared = try CircleImagePipeline.prepare(image: image, crop: crop)
                cancelCrop()
                await upload(prepared)
            } catch {
                message = (error as? CircleImageError)?.errorDescription ?? "That picture couldn't be prepared."
            }
        #endif
    }

    public func retryUpload() async {
        guard let pendingUpload else { return }
        await upload(pendingUpload)
    }

    private func upload(_ prepared: Data) async {
        uploadState = .uploading
        pendingUpload = prepared
        do {
            let url = try await media.store(prepared, kind: .circleAvatar, fileExtension: "jpg", ownerID: ownerID)
            uploadedThisSession.append(url)
            imageURL = url
            imageStoragePath = [circleID.map { $0.rawValue.uuidString.lowercased() }, url.lastPathComponent]
                .compactMap { $0 }.joined(separator: "/")
            kind = .image
            pendingUpload = nil
            uploadState = .idle
            message = nil
        } catch {
            let text = (error as? MediaError)?.errorDescription ?? "Couldn't upload the picture."
            uploadState = .failed(text)
        }
    }

    /// Removing the picture restores the default pea-pod emblem.
    public func removeImage() {
        imageURL = nil
        imageStoragePath = nil
        pendingUpload = nil
        uploadState = .idle
        kind = .default
    }

    /// Cancelling: files uploaded for this draft and not kept are deleted.
    public func discard() async {
        for url in uploadedThisSession where url != original.imageURL {
            await media.delete(url)
        }
        uploadedThisSession = []
    }

    /// Done: files uploaded during editing but not chosen at the end are deleted.
    public func finish() async -> CircleIdentity {
        let final = identity
        for url in uploadedThisSession where url != final.imageURL {
            await media.delete(url)
        }
        uploadedThisSession = []
        return final
    }

    #if DEBUG && canImport(UIKit)
        /// UI tests only (`--ui-test-sample-photos`): feeds a generated photo through the same path as a
        /// picked one, so crop, upload, replace and remove can be tested without the system picker.
        public static var offersSamplePhotos: Bool {
            ProcessInfo.processInfo.arguments.contains("--ui-test-sample-photos")
        }

        public func useSamplePhoto(_ index: Int) {
            let size = CGSize(width: 1200, height: 900)
            let image = UIGraphicsImageRenderer(size: size).image { context in
                (index.isMultiple(of: 2) ? UIColor.systemGreen : UIColor.systemIndigo).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.systemYellow.setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 700, y: 120, width: 360, height: 360))
                UIColor.white.setFill()
                context.fill(CGRect(x: 120, y: 520, width: 520, height: 220))
            }
            if let data = image.jpegData(compressionQuality: 0.9) {
                receivePhoto(data)
            }
        }
    #endif
}
