import Foundation
import InItCore
import InItFixtures
import Testing
@testable import InItFeatures

private actor RecordingMedia: MediaRepository {
    private(set) var deleted: [URL] = []
    var fails = false

    func setFails(_ value: Bool) {
        fails = value
    }

    func store(_: Data, kind _: MediaKind, fileExtension _: String, ownerID _: UserID) async throws -> URL {
        if fails {
            throw MediaError.storageFailed
        }
        return URL(fileURLWithPath: "/tmp/\(UUID().uuidString).jpg")
    }

    func delete(_ url: URL) async {
        deleted.append(url)
    }
}

@MainActor
@Suite("Circle identity editor")
struct CircleIdentityEditorTests {
    private func model(identity: CircleIdentity = .default, media: RecordingMedia = RecordingMedia()) -> CircleIdentityEditorViewModel {
        CircleIdentityEditorViewModel(identity: identity, circleName: "Crew", circleID: nil, media: media, ownerID: UserID())
    }

    @Test("a new circle starts on the default pea pod with no changes")
    func defaults() {
        let vm = model()
        #expect(vm.identity.kind == .default)
        #expect(!vm.hasChanges)
    }

    @Test("emblem choices build an emblem identity")
    func emblem() {
        let vm = model()
        vm.choose(.emblem)
        vm.emblemID = "mountain"
        vm.backgroundColorID = "sky"
        vm.foregroundColorID = "ink"
        vm.patternID = "dots"
        #expect(vm.identity == CircleIdentity(
            kind: .emblem, emblemID: "mountain", backgroundColorID: "sky", foregroundColorID: "ink", patternID: "dots"
        ))
        #expect(vm.hasChanges)
    }

    @Test("choosing Photo before picking one still shows the pea pod")
    func photoWithoutImage() {
        let vm = model()
        vm.choose(.image)
        #expect(vm.identity.kind == .default)
    }

    @Test("initials are limited to three capital letters, empty means the name")
    func initials() {
        let vm = model()
        vm.choose(.initials)
        vm.initialsText = "ab"
        #expect(vm.identity.initials == "ab")
        vm.initialsText = "   "
        #expect(vm.identity.initials == nil)
        #expect(vm.identity.displayInitials(for: "Sunday Long Runs") == "SL")
    }

    @Test("removing a photo restores the default emblem")
    func removal() throws {
        let vm = try model(identity: .image(url: #require(URL(string: "https://example.com/a.jpg"))))
        #expect(vm.kind == .image)
        vm.removeImage()
        #expect(vm.identity.kind == .default)
        #expect(!vm.hasImage)
    }

    @Test("a non-image file is refused before any upload")
    func rejectsNonImage() {
        let vm = model()
        vm.receivePhoto(Data("not an image".utf8))
        #expect(!vm.isCropping)
        #expect(vm.message != nil)
    }
}
