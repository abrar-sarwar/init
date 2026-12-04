import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

/// Records what was stored and removed; can be told to fail.
private actor RecordingMedia: MediaRepository {
    private(set) var stored: [URL] = []
    private(set) var deleted: [URL] = []
    var fails = false

    func setFails(_ value: Bool) {
        fails = value
    }

    func store(_ data: Data, kind: MediaKind, fileExtension: String, ownerID: UserID) async throws -> URL {
        if fails {
            throw MediaError.storageFailed
        }
        guard data.count <= kind.maxBytes else { throw MediaError.tooLarge(limitBytes: kind.maxBytes) }
        let url = URL(fileURLWithPath: "/media/\(ownerID)-\(kind.rawValue)-\(stored.count).\(fileExtension)")
        stored.append(url)
        return url
    }

    func delete(_ url: URL) async {
        deleted.append(url)
    }
}

/// A profile store whose writes can be made to fail.
private actor FailingWrites: ProfileRepository {
    let inner: any ProfileRepository
    init(_ inner: any ProfileRepository) {
        self.inner = inner
    }

    func profile(for userID: UserID) async throws -> UserProfile {
        try await inner.profile(for: userID)
    }

    func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
        try await inner.profiles(for: userIDs)
    }

    func update(_: UserProfile) async throws {
        throw RepositoryError.unauthorized
    }

    func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
        try await inner.isHandleAvailable(handle, excluding: userID)
    }
}

private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])

@MainActor
@Suite("Profile photo and banner editing")
struct ProfileMediaTests {
    private func dependencies(media: RecordingMedia) -> AppDependencies {
        var deps = AppDependencies.preview
        deps.media = media
        return deps
    }

    @Test("saving a photo puts it on the profile and removes the one it replaced")
    func saveReplaces() async throws {
        let media = RecordingMedia()
        let deps = dependencies(media: media)
        let me = deps.currentUserID
        let service = ProfileMediaService(dependencies: deps)
        let first = try await service.store(jpeg, kind: .avatar, for: me)
        try await service.apply(first, kind: .avatar, to: me)
        #expect(try await deps.profiles.profile(for: me).avatarURL == first)
        let second = try await service.store(jpeg, kind: .avatar, for: me)
        try await service.apply(second, kind: .avatar, to: me)
        #expect(try await deps.profiles.profile(for: me).avatarURL == second)
        #expect(await media.deleted == [first], "the old file is removed once the new one is saved")
    }

    @Test("removing restores the default, and the banner is independent of the photo")
    func removeRestoresDefault() async throws {
        let media = RecordingMedia()
        let deps = dependencies(media: media)
        let me = deps.currentUserID
        let service = ProfileMediaService(dependencies: deps)
        let photo = try await service.store(jpeg, kind: .avatar, for: me)
        let banner = try await service.store(jpeg, kind: .banner, for: me)
        try await service.apply(photo, kind: .avatar, to: me)
        try await service.apply(banner, kind: .banner, to: me)
        try await service.apply(nil, kind: .banner, to: me)
        let profile = try await deps.profiles.profile(for: me)
        #expect(profile.bannerURL == nil, "back to the pattern banner")
        #expect(profile.avatarURL == photo, "the photo is untouched")
        #expect(await media.deleted == [banner])
    }

    @Test("nobody can change another person's photo or banner")
    func nonOwnerRefused() async throws {
        let media = RecordingMedia()
        let deps = dependencies(media: media)
        let someoneElse = DevelopmentFixtures.sampleMemberIDs[0]
        let before = try await deps.profiles.profile(for: someoneElse)
        let service = ProfileMediaService(dependencies: deps)
        #expect(!service.canEdit(someoneElse))
        await #expect(throws: ProfileMediaService.Failure.notOwner) {
            try await service.store(jpeg, kind: .avatar, for: someoneElse)
        }
        await #expect(throws: ProfileMediaService.Failure.notOwner) {
            try await service.apply(URL(fileURLWithPath: "/media/x.jpg"), kind: .banner, to: someoneElse)
        }
        await #expect(throws: ProfileMediaService.Failure.notOwner) {
            try await service.apply(nil, kind: .avatar, to: someoneElse)
        }
        #expect(await media.stored.isEmpty, "nothing was even stored")
        #expect(try await deps.profiles.profile(for: someoneElse) == before)

        // The flow refuses to start, and the editor refuses to save, on someone else's profile.
        let editor = ProfilePhotoEditor(ownerID: someoneElse, service: service, onStored: { _, _ in }, onRemove: { _ in })
        #expect(!editor.canEdit)
        editor.begin(.avatar)
        #expect(editor.kind == nil && !editor.isChoosingSource)
        await editor.storePrepared(jpeg, kind: .avatar)
        #expect(editor.errorMessage == ProfileMediaService.Failure.notOwner.errorDescription)
        let profileEditor = ProfileEditorViewModel(profile: before, dependencies: deps)
        #expect(!profileEditor.canEdit)
        profileEditor.bio = "Not mine"
        #expect(await profileEditor.save() == nil)
        #expect(try await deps.profiles.profile(for: someoneElse).bio == before.bio)
    }

    @Test("a failed save keeps the old picture and removes the new file")
    func failedSaveKeepsOld() async throws {
        let media = RecordingMedia()
        var deps = dependencies(media: media)
        let me = deps.currentUserID
        let original = try await deps.profiles.profile(for: me)
        deps.profiles = FailingWrites(deps.profiles)
        let service = ProfileMediaService(dependencies: deps)
        let url = try await service.store(jpeg, kind: .avatar, for: me)
        await #expect(throws: ProfileMediaService.Failure.saveFailed) {
            try await service.apply(url, kind: .avatar, to: me)
        }
        #expect(try await deps.profiles.profile(for: me).avatarURL == original.avatarURL)
        #expect(await media.deleted == [url])
    }

    @Test("a storage failure is reported and can be retried")
    func storageFailureRetry() async throws {
        let media = RecordingMedia()
        await media.setFails(true)
        let deps = dependencies(media: media)
        let me = deps.currentUserID
        var received: [URL] = []
        let service = ProfileMediaService(dependencies: deps)
        let editor = ProfilePhotoEditor(ownerID: me, service: service, onStored: { _, url in
            received.append(url)
            try await service.apply(url, kind: .avatar, to: me)
        }, onRemove: { _ in })
        await editor.storePrepared(jpeg, kind: .avatar)
        #expect(editor.errorMessage == MediaError.storageFailed.errorDescription)
        #expect(received.isEmpty)
        editor.clearError()
        await media.setFails(false)
        await editor.storePrepared(jpeg, kind: .avatar)
        #expect(editor.errorMessage == nil)
        #expect(received.count == 1)
        #expect(try await deps.profiles.profile(for: me).avatarURL == received.first)
    }

    @Test("a picture the screen refuses is removed again")
    func refusedIsDiscarded() async {
        let media = RecordingMedia()
        let deps = dependencies(media: media)
        let editor = ProfilePhotoEditor(
            ownerID: deps.currentUserID,
            service: ProfileMediaService(dependencies: deps),
            onStored: { _, _ in throw ProfileMediaService.Failure.saveFailed },
            onRemove: { _ in }
        )
        await editor.storePrepared(jpeg, kind: .banner)
        #expect(await media.stored.count == 1)
        #expect(await media.deleted == media.stored)
        #expect(editor.errorMessage == ProfileMediaService.Failure.saveFailed.errorDescription)
    }

    @Test("only a person's own photo and banner kinds are accepted")
    func kinds() async {
        let media = RecordingMedia()
        let deps = dependencies(media: media)
        let service = ProfileMediaService(dependencies: deps)
        await #expect(throws: ProfileMediaService.Failure.unsupportedKind) {
            try await service.store(jpeg, kind: .circleAvatar, for: deps.currentUserID)
        }
        let editor = ProfilePhotoEditor(ownerID: deps.currentUserID, service: service, onStored: { _, _ in }, onRemove: { _ in })
        editor.begin(.video)
        #expect(editor.kind == nil)
        editor.begin(.banner)
        #expect(editor.kind == .banner && editor.isChoosingSource)
        #expect(editor.format == .banner)
        editor.choose(.library)
        #expect(editor.isPickingFromLibrary && !editor.isChoosingSource)
    }

    @Test("removing from the flow restores the default and closes it")
    func removeFromFlow() async {
        let media = RecordingMedia()
        let deps = dependencies(media: media)
        var removed: [MediaKind] = []
        let editor = ProfilePhotoEditor(
            ownerID: deps.currentUserID,
            service: ProfileMediaService(dependencies: deps),
            onStored: { _, _ in },
            onRemove: { removed.append($0) }
        )
        editor.begin(.avatar)
        await editor.removeCurrent()
        #expect(removed == [.avatar])
        #expect(editor.kind == nil && !editor.isBusy)
    }

    @Test("the profile editor saves new pictures with the profile, and cancelling removes them")
    func editorStagesAndCancels() async throws {
        let media = RecordingMedia()
        let deps = dependencies(media: media)
        let me = deps.currentUserID
        let profile = try await deps.profiles.profile(for: me)

        let cancelled = ProfileEditorViewModel(profile: profile, dependencies: deps)
        await cancelled.setImage(data: jpeg, kind: .avatar)
        await cancelled.setImage(data: jpeg, kind: .avatar)
        #expect(cancelled.hasUnsavedPictures)
        let shown = try #require(cancelled.avatarURL)
        await cancelled.discardUnsaved()
        let firstTwo = await media.stored
        #expect(await Set(media.deleted) == Set(firstTwo), "both unsaved pictures are gone")
        #expect(firstTwo.contains(shown))
        #expect(try await deps.profiles.profile(for: me).avatarURL == profile.avatarURL, "nothing was saved")

        let saved = ProfileEditorViewModel(profile: profile, dependencies: deps)
        await saved.setImage(data: jpeg, kind: .banner)
        let banner = try #require(saved.bannerURL)
        #expect(await saved.save()?.bannerURL == banner)
        #expect(!saved.hasUnsavedPictures)
        #expect(try await deps.profiles.profile(for: me).bannerURL == banner)

        // Removing the banner and saving restores the default and removes the file.
        let again = try await ProfileEditorViewModel(profile: deps.profiles.profile(for: me), dependencies: deps)
        again.removeImage(kind: .banner)
        #expect(await again.save()?.bannerURL == nil)
        #expect(await media.deleted.contains(banner))
    }

    @Test("a picture picked and then removed in the editor is deleted when the profile is saved")
    func pickedThenRemovedIsDeleted() async throws {
        let media = RecordingMedia()
        let deps = dependencies(media: media)
        let me = deps.currentUserID
        let editor = try await ProfileEditorViewModel(profile: deps.profiles.profile(for: me), dependencies: deps)
        await editor.setImage(data: jpeg, kind: .avatar)
        await editor.setImage(data: jpeg, kind: .banner)
        let photo = try #require(editor.avatarURL)
        let banner = try #require(editor.bannerURL)
        editor.removeImage(kind: .avatar)
        editor.removeImage(kind: .banner)
        let saved = try #require(await editor.save())
        #expect(saved.avatarURL == nil && saved.bannerURL == nil)
        #expect(!editor.hasUnsavedPictures)
        let deleted = await media.deleted
        #expect(deleted.contains(photo) && deleted.contains(banner), "no orphaned file is left behind")

        // A picture that is kept is never deleted.
        let keeper = try await ProfileEditorViewModel(profile: deps.profiles.profile(for: me), dependencies: deps)
        await keeper.setImage(data: jpeg, kind: .avatar)
        let kept = try #require(keeper.avatarURL)
        #expect(await keeper.save()?.avatarURL == kept)
        #expect(await !media.deleted.contains(kept))
    }

    @Test("a photo from the camera reaches the crop step only after the camera has closed")
    func cameraHandsOverAfterDismiss() {
        let deps = dependencies(media: RecordingMedia())
        let editor = ProfilePhotoEditor(
            ownerID: deps.currentUserID, service: ProfileMediaService(dependencies: deps), onStored: { _, _ in }, onRemove: { _ in }
        )
        editor.begin(.avatar)
        editor.choose(.camera)
        #expect(editor.isUsingCamera)
        editor.captured(jpeg)
        #expect(!editor.isUsingCamera, "the camera starts closing")
        #expect(!editor.isCropping, "the crop screen waits for the camera to close")
        #expect(editor.pendingCapture == jpeg)
        #expect(editor.cameraDidDismiss() == jpeg, "the photo is handed on once the camera has closed")
        #expect(editor.pendingCapture == nil)
        #expect(editor.cameraDidDismiss() == nil, "and only once")

        // Cancelling the camera hands nothing on and ends the flow.
        editor.cancelCrop()
        editor.begin(.banner)
        editor.choose(.camera)
        editor.cameraCancelled()
        #expect(!editor.isUsingCamera && editor.kind == nil)
        #expect(editor.cameraDidDismiss() == nil)

        // Nothing is held for someone else's profile.
        let other = ProfilePhotoEditor(
            ownerID: DevelopmentFixtures.sampleMemberIDs[0], service: ProfileMediaService(dependencies: deps),
            onStored: { _, _ in }, onRemove: { _ in }
        )
        other.captured(jpeg)
        #expect(other.pendingCapture == nil)
    }

    @Test("an old error is cleared when the crop is cancelled or a new picture is stored")
    func staleErrorsCleared() async {
        let media = RecordingMedia()
        await media.setFails(true)
        let deps = dependencies(media: media)
        let editor = ProfilePhotoEditor(
            ownerID: deps.currentUserID, service: ProfileMediaService(dependencies: deps), onStored: { _, _ in }, onRemove: { _ in }
        )
        await editor.storePrepared(jpeg, kind: .avatar)
        #expect(editor.errorMessage != nil)
        editor.cancelCrop()
        #expect(editor.errorMessage == nil)
        await editor.storePrepared(jpeg, kind: .avatar)
        #expect(editor.errorMessage != nil)
        await media.setFails(false)
        await editor.storePrepared(jpeg, kind: .avatar)
        #expect(editor.errorMessage == nil, "a successful retry shows no leftover error")
    }

    @Test("a photo changed from Settings is saved even if Settings closes mid-save")
    func settingsAppliesWhenReleased() async throws {
        let media = RecordingMedia()
        let deps = dependencies(media: media)
        let me = deps.currentUserID
        var model: SettingsViewModel? = SettingsViewModel(dependencies: deps, hasSession: false)
        let editor = try #require(model?.photoEditor)
        weak var released = model
        model = nil
        #expect(released == nil, "the editor does not keep Settings alive")
        await editor.storePrepared(jpeg, kind: .avatar)
        let stored = await media.stored
        #expect(try await deps.profiles.profile(for: me).avatarURL == stored.first)
        #expect(editor.errorMessage == nil)
    }
}
