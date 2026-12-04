import Foundation
import InItCore
import Observation
#if canImport(UIKit)
    import UIKit
#endif

/// Saves and removes a person's own photo and banner. Only ever for the signed-in person: another
/// person's profile is refused here, before anything is stored or written.
public struct ProfileMediaService: Sendable {
    public enum Failure: Error, Sendable, Hashable, LocalizedError {
        case notOwner
        case unsupportedKind
        case storage(String)
        case saveFailed

        public var errorDescription: String? {
            switch self {
            case .notOwner: "You can only change your own profile."
            case .unsupportedKind: "That picture can't be changed here."
            case let .storage(message): message
            case .saveFailed: "Couldn't save your profile. Your previous picture is unchanged. Try again."
            }
        }
    }

    private let dependencies: AppDependencies
    private let persistPicture: @Sendable (URL?, MediaKind, UserID) async throws -> Void

    /// - Parameter persistPicture: how one changed picture is written (only that picture, so a save elsewhere can't
    ///   undo it). Defaults to the profile store; the app passes the session's `setPicture` so every screen that
    ///   reads the session's profile sees the change at once.
    public init(
        dependencies: AppDependencies,
        persistPicture: (@Sendable (URL?, MediaKind, UserID) async throws -> Void)? = nil
    ) {
        self.dependencies = dependencies
        let profiles = dependencies.profiles
        self.persistPicture = persistPicture ?? { try await profiles.setPicture($0, kind: $1, for: $2) }
    }

    /// Whether the signed-in person may change the pictures of the profile with this id.
    public func canEdit(_ profileID: UserID) -> Bool {
        profileID == dependencies.currentUserID
    }

    /// Stores an already prepared picture and returns where it is. The profile itself is not changed.
    public func store(_ jpeg: Data, kind: MediaKind, for owner: UserID) async throws -> URL {
        guard canEdit(owner) else { throw Failure.notOwner }
        guard ProfileImageFormat.forKind(kind) != nil else { throw Failure.unsupportedKind }
        do {
            return try await dependencies.media.store(jpeg, kind: kind, fileExtension: "jpg", ownerID: owner)
        } catch let error as MediaError {
            throw Failure.storage(error.errorDescription ?? "Couldn't save the picture.")
        } catch {
            throw Failure.storage("Couldn't save the picture.")
        }
    }

    /// Makes `url` the profile's picture of this kind (`nil` restores the default: initials or the pattern banner),
    /// written onto the latest stored profile so nothing else on it is disturbed.
    ///
    /// With profile media on the server, a picture on this device is uploaded first and the profile saves its https
    /// URL; the device file stays as the owner's cached copy. If the upload fails, nothing changes. The picture it
    /// replaced (on the server and on this device) is removed only after the profile is saved; if saving fails, the
    /// new picture is removed instead and the old one kept.
    @discardableResult
    public func apply(_ url: URL?, kind: MediaKind, to owner: UserID) async throws -> UserProfile {
        guard canEdit(owner) else { throw Failure.notOwner }
        guard ProfileImageFormat.forKind(kind) != nil else { throw Failure.unsupportedKind }
        var profile: UserProfile
        do {
            profile = try await dependencies.profiles.profile(for: owner)
        } catch {
            if let url {
                await discard(url)
            }
            throw Failure.saveFailed
        }
        let previous = kind == .avatar ? profile.avatarURL : profile.bannerURL
        guard previous != url else { return profile }
        let saved: URL?
        do {
            saved = try await publish(url, kind: kind, owner: owner)
        } catch {
            if let url {
                await discard(url)
            }
            throw error
        }
        do {
            try await persistPicture(saved, kind, owner)
        } catch {
            // The write may have landed even though the answer was lost (or another save set this same picture):
            // read the profile again before taking anything back, and never delete what it now points to.
            let current = try? await dependencies.profiles.profile(for: owner)
            guard let current, current.picture(kind) == saved else {
                if let saved, saved != url {
                    await unpublish(saved, owner: owner)
                }
                if let url {
                    await discard(url)
                }
                throw Failure.saveFailed
            }
        }
        profile.setPicture(saved, kind: kind)
        if let previous, previous != saved {
            await removePicture(previous, owner: owner)
        }
        return profile
    }

    /// The URL to save on the profile for a picture: with profile media on the server, a file on this device is
    /// uploaded to the owner's own folder (kept here as its cached copy) and its https URL returned. Otherwise the
    /// URL as it is.
    public func publish(_ url: URL?, kind: MediaKind, owner: UserID) async throws -> URL? {
        guard canEdit(owner) else { throw Failure.notOwner }
        guard let url, url.isFileURL, let uploads = dependencies.profileMediaUploads else { return url }
        do {
            let data = try Data(contentsOf: url)
            return try await uploads.upload(data, kind: kind, owner: owner, localCopy: url)
        } catch {
            throw Failure.storage("Couldn't upload the picture. Your previous picture is unchanged. Try again.")
        }
    }

    /// Takes back an upload that never made it onto the profile; the file on this device is left alone.
    public func unpublish(_ url: URL, owner: UserID) async {
        guard canEdit(owner), let uploads = dependencies.profileMediaUploads, uploads.manages(url) else { return }
        await uploads.remove(url, owner: owner)
    }

    /// Removes a picture that is no longer on the profile: from the server (with its copy on this device) or, for a
    /// device-only picture, from this device.
    public func removePicture(_ url: URL, owner: UserID) async {
        guard canEdit(owner) else { return }
        if let uploads = dependencies.profileMediaUploads, uploads.manages(url) {
            if let local = await uploads.remove(url, owner: owner) {
                await dependencies.media.delete(local)
            }
        } else {
            await dependencies.media.delete(url)
        }
    }

    /// Removes a stored picture that never made it onto the profile.
    public func discard(_ url: URL) async {
        await dependencies.media.delete(url)
    }
}

#if canImport(UIKit)
    /// Turns a picked or captured photo into the picture that is stored for a person: upright, cropped to the
    /// format's shape, at its pixel size, re-encoded as JPEG near its target size, with all metadata (location,
    /// camera) dropped because it is redrawn into a fresh bitmap.
    public enum ProfileImagePipeline {
        public static func workingImage(from data: Data) throws -> UIImage {
            try CircleImagePipeline.workingImage(from: data)
        }

        public static func prepare(image: UIImage, crop: PhotoCrop, format: ProfileImageFormat, limitBytes: Int) throws -> Data {
            let shaped = PhotoCrop(aspect: format.aspect, zoom: crop.zoom, offsetX: crop.offsetX, offsetY: crop.offsetY)
            let rect = shaped.sourceRect(imageWidth: Double(image.size.width), imageHeight: Double(image.size.height))
            let data = try CircleImagePipeline.render(
                image: image,
                rect: rect,
                pixelWidth: format.pixelWidth,
                pixelHeight: format.pixelHeight,
                targetBytes: format.targetBytes
            )
            guard data.count <= limitBytes else { throw MediaError.tooLarge(limitBytes: limitBytes) }
            return data
        }
    }
#endif

/// Choosing, cropping and storing a person's own photo or banner: one flow for the profile screen (where the
/// change is saved at once) and the profile editor (where it is saved with the rest).
@MainActor
@Observable
public final class ProfilePhotoEditor {
    public enum Source: Sendable, Hashable {
        case library
        case camera
    }

    /// The picture being changed, while the source choice, picker, camera or crop is up.
    public private(set) var kind: MediaKind?
    public var isChoosingSource = false
    public var isPickingFromLibrary = false
    public var isUsingCamera = false
    public var isCropping = false
    public private(set) var isBusy = false
    public private(set) var errorMessage: String?
    /// A photo taken with the camera, held until the camera has finished closing: presenting the crop screen while
    /// the camera's full-screen cover is still going away would be dropped.
    public private(set) var pendingCapture: Data?
    #if canImport(UIKit)
        public private(set) var cropImage: UIImage?
    #endif

    public let ownerID: UserID
    private let service: ProfileMediaService
    /// Called with each picture stored after a crop. Throwing means it was not taken: it is removed again and the
    /// error is shown.
    private let onStored: @MainActor (MediaKind, URL) async throws -> Void
    private let onRemove: @MainActor (MediaKind) async throws -> Void

    public init(
        ownerID: UserID,
        service: ProfileMediaService,
        onStored: @escaping @MainActor (MediaKind, URL) async throws -> Void,
        onRemove: @escaping @MainActor (MediaKind) async throws -> Void
    ) {
        self.ownerID = ownerID
        self.service = service
        self.onStored = onStored
        self.onRemove = onRemove
    }

    public var canEdit: Bool {
        service.canEdit(ownerID)
    }

    public var format: ProfileImageFormat? {
        kind.flatMap(ProfileImageFormat.forKind)
    }

    /// Starts changing a picture: offers the sources. Does nothing on someone else's profile.
    public func begin(_ kind: MediaKind) {
        guard canEdit, ProfileImageFormat.forKind(kind) != nil else { return }
        self.kind = kind
        errorMessage = nil
        isChoosingSource = true
    }

    public func choose(_ source: Source) {
        guard canEdit, kind != nil else { return }
        isChoosingSource = false
        switch source {
        case .library: isPickingFromLibrary = true
        case .camera: isUsingCamera = true
        }
    }

    /// Back to the default picture (initials, or the pattern banner).
    public func removeCurrent() async {
        guard canEdit, let kind else { return }
        isChoosingSource = false
        isBusy = true
        defer { isBusy = false }
        do {
            try await onRemove(kind)
            self.kind = nil
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    static func message(for error: any Error) -> String {
        (error as? any LocalizedError)?.errorDescription ?? "Couldn't save the picture."
    }

    /// Hands a stored picture on; if it is not taken, removes it again.
    private func deliver(_ url: URL, kind: MediaKind) async throws {
        do {
            try await onStored(kind, url)
        } catch {
            await service.discard(url)
            throw error
        }
    }

    public func clearError() {
        errorMessage = nil
    }

    /// The camera returned a photo. The camera starts closing; the crop screen opens once it has closed.
    public func captured(_ data: Data) {
        guard canEdit, kind != nil else { return }
        pendingCapture = data
        isUsingCamera = false
    }

    /// The camera closed without a photo.
    public func cameraCancelled() {
        isUsingCamera = false
        pendingCapture = nil
        cancelCrop()
    }

    /// The camera's cover has finished closing: hands on the photo it took, if any. On iOS it goes to the crop screen.
    @discardableResult
    public func cameraDidDismiss() -> Data? {
        guard let data = pendingCapture else { return nil }
        pendingCapture = nil
        #if canImport(UIKit)
            receive(data)
        #endif
        return data
    }

    func fail(_ message: String) {
        errorMessage = message
        isBusy = false
    }

    #if canImport(UIKit)
        /// A photo from the library or the camera: shown in the crop screen.
        public func receive(_ data: Data) {
            guard canEdit, kind != nil else { return }
            do {
                cropImage = try ProfileImagePipeline.workingImage(from: data)
                errorMessage = nil
                isCropping = true
            } catch {
                fail((error as? any LocalizedError)?.errorDescription ?? "That photo couldn't be opened.")
            }
        }

        /// Renders the chosen crop, stores it and hands it on.
        public func commit(_ crop: PhotoCrop) async {
            guard canEdit, let kind, let format, let image = cropImage else { return }
            errorMessage = nil
            isBusy = true
            defer { isBusy = false }
            do {
                let data = try ProfileImagePipeline.prepare(image: image, crop: crop, format: format, limitBytes: kind.maxBytes)
                let url = try await service.store(data, kind: kind, for: ownerID)
                try await deliver(url, kind: kind)
                cancelCrop()
            } catch {
                errorMessage = Self.message(for: error)
            }
        }
    #endif

    public func cancelCrop() {
        isCropping = false
        errorMessage = nil
        pendingCapture = nil
        #if canImport(UIKit)
            cropImage = nil
        #endif
        kind = nil
    }

    /// For the screen that shows the result: store an already prepared picture without the crop screen (tests, and
    /// a platform without UIKit).
    public func storePrepared(_ jpeg: Data, kind: MediaKind) async {
        guard canEdit else {
            errorMessage = ProfileMediaService.Failure.notOwner.errorDescription
            return
        }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }
        do {
            let url = try await service.store(jpeg, kind: kind, for: ownerID)
            try await deliver(url, kind: kind)
        } catch {
            errorMessage = Self.message(for: error)
        }
    }
}
