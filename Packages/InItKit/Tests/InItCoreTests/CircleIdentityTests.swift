import Foundation
import InItCore
import Testing

@Suite("Circle identity")
struct CircleIdentityTests {
    private let owner = UserID()

    @Test("a circle with nothing chosen shows the pea pod, never an emoji")
    func defaultIdentity() {
        let circle = Circle(name: "Study Group", ownerID: owner, emoji: "📚")
        #expect(circle.resolvedIdentity.kind == .default)
    }

    @Test("a legitimate uploaded image survives migration")
    func legacyImageIsKept() throws {
        let url = try #require(URL(string: "https://example.com/a.jpg"))
        let circle = Circle(name: "Runners", ownerID: owner, emoji: "🏃", avatarURL: url)
        #expect(circle.resolvedIdentity.kind == .image)
        #expect(circle.resolvedIdentity.imageURL == url)
    }

    @Test("an image identity without an image falls back to the default")
    func brokenImageIdentity() {
        let identity = CircleIdentity(kind: .image)
        #expect(identity.normalized.kind == .default)
    }

    @Test("circles saved before identities existed still decode")
    func backwardCompatibleDecoding() throws {
        let circle = Circle(name: "Old", ownerID: owner, emoji: "🌱")
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(circle)) as? [String: Any])
        object.removeValue(forKey: "identity")
        let data = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(Circle.self, from: data)
        #expect(decoded.identity == nil)
        #expect(decoded.resolvedIdentity == .default)
    }

    @Test("identity round-trips through Codable")
    func codable() throws {
        let identity = CircleIdentity(
            kind: .emblem, emblemID: "bolt", backgroundColorID: "forest", foregroundColorID: "pea", patternID: "dots"
        )
        let decoded = try JSONDecoder().decode(CircleIdentity.self, from: JSONEncoder().encode(identity))
        #expect(decoded == identity)
    }

    @Test("initials come from the first two words")
    func initials() {
        #expect(CircleIdentity.initials(from: "Sunday Long Runs") == "SL")
        #expect(CircleIdentity.initials(from: "book club") == "BC")
        #expect(CircleIdentity.initials(from: "Gym") == "G")
        #expect(CircleIdentity.initials(from: "  ") == "·")
        #expect(CircleIdentity(kind: .initials, initials: "abcd").displayInitials(for: "x") == "ABC")
    }

    @Test("every emblem id is unique and the pod is first")
    func catalog() {
        let ids = CircleEmblemCatalog.emblems.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.first == CircleEmblemCatalog.podID)
        #expect(ids.count == 12)
        #expect(CircleEmblemCatalog.emblem(id: "nope").id == "pod")
    }

    // MARK: Image policy

    @Test("image types are identified by content, not name")
    func sniffing() {
        #expect(CircleImagePolicy.sniff(Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0])) == .jpeg)
        #expect(CircleImagePolicy.sniff(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) == .png)
        #expect(CircleImagePolicy.sniff(Data("<svg/>".utf8)) == nil)
        #expect(throws: CircleImageError.unsupportedType) { try CircleImagePolicy.validateInput(Data("hello world".utf8)) }
        #expect(throws: CircleImageError.empty) { try CircleImagePolicy.validateInput(Data()) }
    }

    @Test("uploads over the limit are refused")
    func uploadLimit() {
        var big = Data([0xFF, 0xD8, 0xFF])
        big.append(Data(count: CircleImagePolicy.maxUploadBytes))
        #expect(throws: CircleImageError.tooLarge(limitBytes: CircleImagePolicy.maxUploadBytes)) {
            try CircleImagePolicy.validateUpload(big)
        }
        #expect(throws: Never.self) { try CircleImagePolicy.validateUpload(Data([0xFF, 0xD8, 0xFF, 1, 2, 3])) }
    }

    // MARK: Crop

    @Test("an unzoomed crop is the centred square")
    func centredCrop() {
        let rect = CircleCrop.identity.sourceRect(imageWidth: 400, imageHeight: 300)
        #expect(rect.side == 300)
        #expect(rect.x == 50)
        #expect(rect.y == 0)
    }

    @Test("dragging cannot reveal outside the photo")
    func clampedDrag() {
        let crop = CircleCrop(zoom: 2, offsetX: 99, offsetY: -99)
        let rect = crop.sourceRect(imageWidth: 400, imageHeight: 400)
        #expect(rect.x >= 0 && rect.y >= 0)
        #expect(rect.x + rect.side <= 400 && rect.y + rect.side <= 400)
    }

    @Test("zoom is limited")
    func zoomLimits() {
        #expect(CircleCrop(zoom: 0.2).zoom == 1)
        #expect(CircleCrop(zoom: 99).zoom == CircleCrop.maxZoom)
    }
}
