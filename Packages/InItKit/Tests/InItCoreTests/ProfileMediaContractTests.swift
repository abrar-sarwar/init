import Foundation
import InItCore
import Testing

/// Contract between the app and migration 0034 (`profile-media`).
@Suite("Supabase 0034 contract")
struct ProfileMediaContractTests {
    private static var root: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        return url
    }

    private static func read(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    @Test("The bucket is private, JPEG only, and as large as the app allows; the path rule matches the app's")
    func bucket() throws {
        let sql = try Self.read("supabase/migrations/0034_profile_media.sql")
        #expect(sql.contains("values ('profile-media', 'profile-media', false, \(MediaKind.avatar.maxBytes), array['image/jpeg'])"))
        #expect(MediaKind.avatar.maxBytes == MediaKind.banner.maxBytes)
        #expect(sql.contains(#"/(avatar|banner)-[A-Za-z0-9_-]{8,64}\.jpg$"#))
        #expect(sql.contains("storage/v1/object/authenticated/profile-media/"))
        #expect(ProfileMediaPath.urlPrefix == "storage/v1/object/authenticated/profile-media/")
    }

    @Test("Only the owner writes; reading only current pictures and never across a block; profiles hold own paths")
    func policies() throws {
        let sql = try Self.read("supabase/migrations/0034_profile_media.sql")
        #expect(sql.contains("on storage.objects for insert"))
        #expect(sql.contains("on storage.objects for delete"))
        #expect(!sql.contains("on storage.objects for update"), "nothing is replaced or moved across buckets")
        #expect(sql.contains("not init_authorization.is_blocked_with(public.profile_media_owner(name))"))
        #expect(sql.contains("and init_authorization.is_current_profile_media(name)"))
        #expect(sql.contains("check (avatar_url is null or public.is_profile_media_path(avatar_url, id, 'avatar'))"))
        #expect(sql.contains("check (banner_url is null or public.is_profile_media_path(banner_url, id, 'banner'))"))
        #expect(sql.contains(
            "revoke insert (avatar_url, banner_url), update (avatar_url, banner_url) on table public.profiles from authenticated;"
        ))
        #expect(sql.contains("create function public.set_own_profile_picture(kind text, object_path text)"))
        #expect(!sql.contains("avatar_url = public.own_profile_media_url"), "a whole-profile save never writes a picture")
        #expect(sql.contains("values ('profile-media', old.id::text || '/')"))
        let test = try Self.read("supabase/tests/profile_media.sql")
        for message in [
            "A picture is readable across a block", "Ana wrote into Bao''s folder", "A direct PATCH of avatar_url was allowed",
            "An old, replaced picture is readable by others", "A deleted account''s profile-media folder was not queued",
            "set_own_profile_picture accepted a foreign host, a victim''s path, the wrong kind or a URL",
        ] {
            #expect(test.contains(message), "\(message)")
        }
    }

    @Test("The app's path rule is the server's: own folder, matching kind")
    func storedPaths() throws {
        let owner = try UserID(#require(UUID(uuidString: "a0000000-0001-4000-8000-0000000000a1")))
        let project = try #require(URL(string: "https://abc.supabase.co"))
        let avatar = try #require(URL(string: "a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg"))
        #expect(ProfileMediaPath.storedPath(for: avatar, kind: .avatar, owner: owner, project: project) == avatar.relativeString)
        #expect(ProfileMediaPath.storedPath(for: avatar, kind: .banner, owner: owner, project: project) == nil)
    }
}
