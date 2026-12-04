import Foundation
import Testing
@testable import InItCore
@testable import InItSupabase

/// PostgREST chooses a function by the parameter names in the body. A missing key (rather than a
/// null) makes the call match nothing (PGRST202), which is how opening a friends-only focus room
/// failed on a real device. Every optional parameter must be sent, as null when empty.
@Suite("RPC parameters send every key")
struct RPCParameterEncodingTests {
    private func keys(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func openingARoomSendsEmptyOptionalsAsNull() throws {
        let body = try keys(SupabaseFocusRoomRepository.OpenParameters(
            room_id: UUID(), room_title: "Lock in", room_access: "friends", room_circle: nil, invitees: nil,
            starts_in_seconds: 0, planned: nil, note: nil
        ))
        #expect(Set(body.keys) == [
            "room_id",
            "room_title",
            "room_access",
            "room_circle",
            "invitees",
            "starts_in_seconds",
            "planned",
            "note"
        ])
        #expect(body["room_circle"] is NSNull)
        #expect(body["invitees"] is NSNull)
    }

    @Test func roomEventsSendAnEmptyNoteAsNull() throws {
        let body = try keys(SupabaseFocusRoomRepository.EventParameters(target: UUID(), event_kind: "leave", event_id: UUID(), note: nil))
        #expect(body["note"] is NSNull)
        #expect(body.count == 4)
    }

    @Test func aChallengeWithoutACircleSendsNull() throws {
        let body = try keys(SupabaseGroupChallengeRepository.CreateParameters(
            challenge_id: UUID(), challenge_title: "Study", challenge_detail: "", challenge_kind: "collaborative",
            challenge_measure: .count(unitLabel: "sessions"), challenge_target: 10, challenge_categories: ["education"],
            challenge_circle: nil,
            starts: Date(timeIntervalSince1970: 0), ends: Date(timeIntervalSince1970: 86_400)
        ))
        #expect(body["challenge_circle"] is NSNull)
        #expect(body.count == 10)
    }
}

@Suite("A profile save never sends a picture that lives on one device")
struct ProfilePictureUploadGuardTests {
    @Test("A file path is replaced by the server's https picture or none; https and removal go as they are")
    func onlyHTTPS() {
        let me = UserID()
        let file = URL(fileURLWithPath: "/var/mobile/media/a.jpg")
        let web = URL(string: "https://example.com/a.jpg")
        var profile = UserProfile(id: me, handle: "ana", displayName: "Ana")
        profile.avatarURL = file
        profile.bannerURL = file

        let noServer = SupabaseProfileRepository.withShareablePictures(profile, server: nil)
        #expect(noServer.avatarURL == nil && noServer.bannerURL == nil)

        var server = profile
        server.avatarURL = web
        server.bannerURL = file // an older row that already holds a path is not repeated
        let kept = SupabaseProfileRepository.withShareablePictures(profile, server: server)
        #expect(kept.avatarURL == web)
        #expect(kept.bannerURL == nil)

        let someoneElse = UserProfile(id: UserID(), handle: "bo", displayName: "Bo", avatarURL: web)
        #expect(SupabaseProfileRepository.withShareablePictures(profile, server: someoneElse).avatarURL == nil)

        var removed = profile
        removed.avatarURL = nil
        removed.bannerURL = web
        let sent = SupabaseProfileRepository.withShareablePictures(removed, server: server)
        #expect(sent.avatarURL == nil, "a removal is sent")
        #expect(sent.bannerURL == web)
    }
}
