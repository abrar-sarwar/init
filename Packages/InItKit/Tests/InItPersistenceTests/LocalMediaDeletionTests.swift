import Foundation
import InItCore
import Testing
@testable import InItPersistence

@Suite("Deleting a stored picture touches only the media folder")
struct LocalMediaDeletionTests {
    @Test("A file directly in the media folder is removed; nothing outside it is, however the URL is written")
    func onlyInsideMediaFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("init-media-\(UUID().uuidString)")
        let store = LocalStore(directory: root)
        let repo = LocalMediaRepository(store: store)
        let owner = UserID()
        let mine = try await repo.store(Data([1, 2, 3]), kind: .avatar, fileExtension: "jpg", ownerID: owner)

        // A file next to the media folder, and one in a folder inside it.
        let media = store.mediaDirectory
        let outside = media.deletingLastPathComponent().appendingPathComponent("keep.json")
        try Data([9]).write(to: outside)
        let nestedFolder = media.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedFolder, withIntermediateDirectories: true)
        let nested = nestedFolder.appendingPathComponent("keep.jpg")
        try Data([9]).write(to: nested)

        for attempt in [
            URL(string: "file://" + media.path + "/../keep.json"),
            URL(string: "file://" + media.path + "/./../keep.json"),
            URL(string: "file://" + media.path + "-evil/keep.json"),
            URL(string: "file://" + media.path + "/.."),
            URL(string: "file://" + media.path + "/."),
            Optional(nested),
            Optional(media),
            URL(string: "https://example.com/" + mine.lastPathComponent),
        ] {
            try await repo.delete(#require(attempt))
        }
        #expect(FileManager.default.fileExists(atPath: outside.path), "a file beside the media folder stays")
        #expect(FileManager.default.fileExists(atPath: nested.path), "a file in a folder inside it stays")
        #expect(FileManager.default.fileExists(atPath: mine.path), "nothing above removed the stored picture")

        await repo.delete(mine)
        #expect(!FileManager.default.fileExists(atPath: mine.path), "the stored picture itself is removed")
        try? FileManager.default.removeItem(at: root)
    }
}
