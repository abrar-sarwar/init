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

@Suite("Profile pictures are stored as paths in the owner's own folder; the host is the app's own")
struct ProfilePicturePathTests {
    private let project = URL(string: "https://abc.supabase.co")!
    private let me = UserID(UUID(uuidString: "a0000000-0001-4000-8000-0000000000a1")!)
    private let victim = UserID(UUID(uuidString: "b0000000-0002-4000-8000-0000000000b2")!)

    @Test("Only a picture of the right kind in the owner's own folder, on this project or as a bare path, is stored")
    func storedPaths() throws {
        let own = "a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg"
        let prefix = "storage/v1/object/authenticated/profile-media/"
        let stable = try #require(URL(string: "https://abc.supabase.co/" + prefix + own))
        #expect(SupabaseProfileRepository.picturePath(stable, kind: .avatar, owner: me, project: project) == own)
        #expect(try SupabaseProfileRepository.picturePath(#require(URL(string: own)), kind: .avatar, owner: me, project: project) == own)
        let refused = [
            "https://attacker.example/" + prefix + own,
            "https://abc.supabase.co@attacker.example/" + prefix + own,
            "https://user@abc.supabase.co/" + prefix + own,
            "https://abc.supabase.co:8443/" + prefix + own,
            "https://abc.supabase.co/" + prefix + own + "?x=1",
            "http://abc.supabase.co/" + prefix + own,
            "https://abc.supabase.co/" + prefix + "b0000000-0002-4000-8000-0000000000b2/avatar-abcdef1234.jpg",
            "b0000000-0002-4000-8000-0000000000b2/avatar-abcdef1234.jpg",
            "file:///var/mobile/a.jpg",
        ]
        for text in refused {
            let url = try #require(URL(string: text))
            #expect(SupabaseProfileRepository.picturePath(url, kind: .avatar, owner: me, project: project) == nil, "\(text)")
        }
        #expect(SupabaseProfileRepository.picturePath(stable, kind: .banner, owner: me, project: project) == nil, "wrong kind")
    }

    @Test("A stored path is shown as a URL on this project; anything else a row holds is dropped")
    func projectURLs() {
        let own = "a0000000-0001-4000-8000-0000000000a1/banner-abcdef1234.jpg"
        let shown = SupabaseProfileRepository.projectURL(URL(string: own), kind: .banner, owner: me, project: project)
        #expect(shown?.absoluteString == "https://abc.supabase.co/storage/v1/object/authenticated/profile-media/" + own)
        #expect(SupabaseProfileRepository.projectURL(URL(string: own), kind: .banner, owner: victim, project: project) == nil)
        #expect(SupabaseProfileRepository.projectURL(
            URL(string: "https://tracker.example/p.jpg"),
            kind: .banner,
            owner: me,
            project: project
        ) == nil)
        #expect(SupabaseProfileRepository.projectURL(nil, kind: .avatar, owner: me, project: project) == nil)
    }
}

@Suite("my_blocked_people: how the server's answer is read")
struct BlockedPeopleRPCTests {
    @Test("Rows become blocked people with handle, name and time; a missing profile has no name")
    func decodes() throws {
        let json = """
        [{"blocked_id":"b0000000-0002-4000-8000-0000000000b2","handle":"bao","display_name":"Bao Tran",
          "blocked_at":"2026-12-04T10:15:00.123456+00:00"},
         {"blocked_id":"c0000000-0003-4000-8000-0000000000c3","handle":null,"display_name":null,
          "blocked_at":"2026-12-03T09:00:00+00:00"}]
        """
        let people = try SupabaseBlockRepository.decodeBlockedPeople(Data(json.utf8))
        #expect(people.count == 2)
        #expect(try people[0].id == UserID(#require(UUID(uuidString: "b0000000-0002-4000-8000-0000000000b2"))))
        #expect(people[0].handle == "bao" && people[0].displayName == "Bao Tran" && people[0].isNamed)
        #expect(people[0].blockedAt != nil)
        #expect(!people[1].isNamed && people[1].blockedAt != nil)
        #expect(try SupabaseBlockRepository.decodeBlockedPeople(Data("[]".utf8)).isEmpty)
    }
}
