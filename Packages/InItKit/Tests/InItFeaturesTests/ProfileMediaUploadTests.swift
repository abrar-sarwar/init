import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

/// A profile store that records the order of writes relative to uploads, and can be told to fail.
private actor OrderedProfiles: ProfileRepository {
    let inner: any ProfileRepository
    let uploads: InMemoryProfileMediaStore
    private(set) var objectsAtSave: [[String]] = []
    var fails = false
    /// The write lands, but its answer is lost (the caller sees an error).
    var losesAnswer = false

    init(_ inner: any ProfileRepository, uploads: InMemoryProfileMediaStore) {
        self.inner = inner
        self.uploads = uploads
    }

    func setFails(_ value: Bool) {
        fails = value
    }

    func setLosesAnswer(_ value: Bool) {
        losesAnswer = value
    }

    func profile(for userID: UserID) async throws -> UserProfile {
        try await inner.profile(for: userID)
    }

    func profiles(for userIDs: [UserID]) async throws -> [UserProfile] {
        try await inner.profiles(for: userIDs)
    }

    func update(_ profile: UserProfile) async throws {
        await objectsAtSave.append(uploads.objectNames)
        if fails {
            throw RepositoryError.unauthorized
        }
        try await inner.update(profile)
        if losesAnswer {
            throw URLError(.networkConnectionLost)
        }
    }

    func isHandleAvailable(_ handle: String, excluding userID: UserID?) async throws -> Bool {
        try await inner.isHandleAvailable(handle, excluding: userID)
    }
}

/// Media on a real temporary folder, so uploads can read the stored file back.
private actor FolderMedia: MediaRepository {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("init-upload-\(UUID().uuidString)")
    private(set) var deleted: [URL] = []

    func store(_ data: Data, kind: MediaKind, fileExtension: String, ownerID: UserID) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(kind.rawValue)-\(UUID().uuidString).\(fileExtension)")
        try data.write(to: url)
        return url
    }

    func delete(_ url: URL) async {
        deleted.append(url)
        try? FileManager.default.removeItem(at: url)
    }
}

private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])

@MainActor
@Suite("Profile pictures other people can see (profile-media)")
struct ProfileMediaUploadTests {
    private struct Rig {
        var deps: AppDependencies
        let uploads: InMemoryProfileMediaStore
        let profiles: OrderedProfiles
        let media: FolderMedia
        var me: UserID {
            deps.currentUserID
        }
    }

    private func rig() -> Rig {
        var deps = AppDependencies.preview
        let uploads = InMemoryProfileMediaStore(signedIn: deps.currentUserID)
        let profiles = OrderedProfiles(deps.profiles, uploads: uploads)
        let media = FolderMedia()
        deps.profiles = profiles
        deps.media = media
        deps.profileMediaUploads = uploads
        return Rig(deps: deps, uploads: uploads, profiles: profiles, media: media)
    }

    @Test("The picture is uploaded before the profile is saved, and the profile keeps its https URL")
    func uploadThenSave() async throws {
        let rig = rig()
        let service = ProfileMediaService(dependencies: rig.deps)
        let local = try await service.store(jpeg, kind: .avatar, for: rig.me)
        let saved = try await service.apply(local, kind: .avatar, to: rig.me)
        let url = try #require(saved.avatarURL)
        #expect(url.scheme == "https")
        #expect(rig.uploads.manages(url))
        let atSave = await rig.profiles.objectsAtSave
        #expect(atSave.count == 1 && atSave[0].count == 1, "the object existed when the profile was saved")
        #expect(try await rig.deps.profiles.profile(for: rig.me).avatarURL == url)
        #expect(await rig.uploads.displayURL(for: url) == local, "the owner is shown the copy on this device")
        #expect(await rig.media.deleted.isEmpty, "the device copy is kept as a cache")

        // Replacing it removes the old object, and its device copy, only after the new profile is saved.
        let second = try await service.store(jpeg, kind: .avatar, for: rig.me)
        let replaced = try await service.apply(second, kind: .avatar, to: rig.me)
        #expect(await rig.uploads.objectNames.count == 1)
        let atSecondSave = await rig.profiles.objectsAtSave
        #expect(atSecondSave.last?.count == 2, "both objects existed when the new profile was saved")
        #expect(replaced.avatarURL != url)
        #expect(await rig.media.deleted == [local])
    }

    @Test("A failed upload changes nothing and keeps the old picture")
    func uploadFailureKeepsOld() async throws {
        let rig = rig()
        let service = ProfileMediaService(dependencies: rig.deps)
        let first = try await service.apply(service.store(jpeg, kind: .banner, for: rig.me), kind: .banner, to: rig.me)
        await rig.uploads.setFailsUploads(true)
        let local = try await service.store(jpeg, kind: .banner, for: rig.me)
        await #expect(throws: ProfileMediaService.Failure.self) {
            try await service.apply(local, kind: .banner, to: rig.me)
        }
        #expect(try await rig.deps.profiles.profile(for: rig.me).bannerURL == first.bannerURL)
        #expect(await rig.uploads.objectNames.count == 1)
        #expect(await rig.media.deleted.contains(local), "the unused device file is removed")
        #expect(await rig.profiles.objectsAtSave.count == 1, "the profile was not saved again")
    }

    @Test("A failed save removes the new upload and keeps the old picture")
    func saveFailureRemovesUpload() async throws {
        let rig = rig()
        let service = ProfileMediaService(dependencies: rig.deps)
        let first = try await service.apply(service.store(jpeg, kind: .avatar, for: rig.me), kind: .avatar, to: rig.me)
        await rig.profiles.setFails(true)
        let local = try await service.store(jpeg, kind: .avatar, for: rig.me)
        await #expect(throws: ProfileMediaService.Failure.saveFailed) {
            try await service.apply(local, kind: .avatar, to: rig.me)
        }
        #expect(try await rig.deps.profiles.profile(for: rig.me).avatarURL == first.avatarURL)
        let names = await rig.uploads.objectNames
        #expect(names.count == 1)
        #expect(try names.first
            .map { ProfileMediaPath.url(for: $0, project: InMemoryProfileMediaStore.project) } == #require(first.avatarURL))
    }

    @Test("A save whose answer was lost keeps the picture the profile now points to")
    func lostAnswerKeepsSavedPicture() async throws {
        let rig = rig()
        let service = ProfileMediaService(dependencies: rig.deps)
        await rig.profiles.setLosesAnswer(true)
        let local = try await service.store(jpeg, kind: .avatar, for: rig.me)
        let saved = try await service.apply(local, kind: .avatar, to: rig.me)
        let url = try #require(saved.avatarURL)
        #expect(try await rig.deps.profiles.profile(for: rig.me).avatarURL == url)
        #expect(await rig.uploads.objectNames.count == 1, "the object the profile points to was not deleted")
        #expect(await rig.media.deleted.isEmpty)
    }

    @Test("Objects go only into the owner's folder; another person's folder is refused")
    func ownerOnlyPaths() async throws {
        let rig = rig()
        let other = DevelopmentFixtures.sampleMemberIDs[0]
        await #expect(throws: RepositoryError.unauthorized) {
            try await rig.uploads.upload(jpeg, kind: .avatar, owner: other, localCopy: nil)
        }
        let theirs = try #require(ProfileMediaPath.objectName(owner: other, kind: .avatar))
        await #expect(throws: RepositoryError.unauthorized) {
            try await rig.uploads.write(jpeg, objectName: theirs)
        }
        let url = try await rig.uploads.upload(jpeg, kind: .banner, owner: rig.me, localCopy: nil)
        let name = try #require(ProfileMediaPath.objectName(in: url, project: InMemoryProfileMediaStore.project))
        #expect(name.hasPrefix(ProfileMediaPath.folder(of: rig.me) + "/banner-") && name.hasSuffix(".jpg"))
        #expect(ProfileMediaPath.owner(of: name) == rig.me)
        #expect(await rig.uploads.remove(url, owner: other) == nil)
        #expect(await rig.uploads.objectNames == [name], "someone else can't remove it")

        // The app layer refuses another person's profile before anything is uploaded.
        let service = ProfileMediaService(dependencies: rig.deps)
        await #expect(throws: ProfileMediaService.Failure.notOwner) {
            try await service.publish(URL(fileURLWithPath: "/tmp/x.jpg"), kind: .avatar, owner: other)
        }
    }

    @Test("Object names and URLs: only the bucket's shape is accepted")
    func pathShape() throws {
        let me = UserID()
        let project = try #require(URL(string: "https://abc.supabase.co"))
        let name = try #require(ProfileMediaPath.objectName(owner: me, kind: .avatar, token: "abcdef12"))
        #expect(ProfileMediaPath.owner(of: name) == me)
        #expect(ProfileMediaPath.objectName(owner: me, kind: .video) == nil)
        let url = ProfileMediaPath.url(for: name, project: project)
        #expect(url.absoluteString.hasPrefix("https://abc.supabase.co/storage/v1/object/authenticated/profile-media/"))
        #expect(ProfileMediaPath.objectName(in: url, project: project) == name)
        let folder = ProfileMediaPath.folder(of: me)
        for bad in [
            "\(folder)/notes-abcdef12.jpg",
            "\(folder)/avatar-abcdef12.png",
            "\(folder)/avatar-abc.jpg",
            "\(folder)/../avatar-abcdef12.jpg",
            "x/avatar-abcdef12.jpg",
            "\(folder.uppercased())/avatar-abcdef12.jpg"
        ] {
            #expect(ProfileMediaPath.owner(of: bad) == nil, "\(bad)")
        }
        #expect(try ProfileMediaPath.objectName(
            in: #require(URL(string: "https://evil.example/storage/v1/object/authenticated/profile-media/\(name)")),
            project: project
        ) == nil)
        #expect(try ProfileMediaPath.objectName(
            in: #require(URL(string: "http://abc.supabase.co/storage/v1/object/authenticated/profile-media/\(name)")),
            project: project
        ) == nil)
    }

    @Test("Without profile media on the server, pictures stay on the device as before")
    func localOnlyUnchanged() async throws {
        var rig = rig()
        rig.deps.profileMediaUploads = nil
        let service = ProfileMediaService(dependencies: rig.deps)
        let local = try await service.store(jpeg, kind: .avatar, for: rig.me)
        #expect(try await service.apply(local, kind: .avatar, to: rig.me).avatarURL == local)
        #expect(await rig.uploads.objectNames.isEmpty)
    }

    @Test("The profile editor uploads new pictures before it saves, and a failed upload saves nothing")
    func editorUploads() async throws {
        let rig = rig()
        let editor = try await ProfileEditorViewModel(profile: rig.deps.profiles.profile(for: rig.me), dependencies: rig.deps)
        await editor.setImage(data: jpeg, kind: .avatar)
        let local = try #require(editor.avatarURL)
        let saved = try #require(await editor.save())
        #expect(saved.avatarURL?.scheme == "https")
        #expect(await rig.profiles.objectsAtSave.last?.count == 1)
        #expect(FileManager.default.fileExists(atPath: local.path), "the device copy stays as the cache")

        let again = try await ProfileEditorViewModel(profile: rig.deps.profiles.profile(for: rig.me), dependencies: rig.deps)
        await again.setImage(data: jpeg, kind: .banner)
        await rig.uploads.setFailsUploads(true)
        #expect(await again.save() == nil)
        #expect(again.errorMessage != nil)
        #expect(try await rig.deps.profiles.profile(for: rig.me).bannerURL == saved.bannerURL)
    }

    @Test("Another person's picture is shown through the store, and not across a block")
    func display() async throws {
        let rig = rig()
        let url = try await rig.uploads.upload(jpeg, kind: .avatar, owner: rig.me, localCopy: nil)
        #expect(await rig.uploads.displayURL(for: url) == url)
        await rig.uploads.setBlocked([rig.me])
        #expect(await rig.uploads.displayURL(for: url) == nil)
        let elsewhere = try #require(URL(string: "https://example.com/a.jpg"))
        #expect(await rig.uploads.displayURL(for: elsewhere) == nil, "an https picture that is not ours is never loaded")
        let file = URL(fileURLWithPath: "/tmp/a.jpg")
        #expect(await rig.uploads.displayURL(for: file) == file, "a device file is shown as it is")
        let name = try #require(ProfileMediaPath.objectName(in: url, project: InMemoryProfileMediaStore.project))
        await rig.uploads.setBlocked([])
        #expect(try await rig.uploads.displayURL(for: #require(URL(string: name))) == url, "a bare stored path resolves too")
    }
}
