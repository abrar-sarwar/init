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

    @Test("Only the owner writes; reading stops at a block; profiles hold only https pictures in the caller's folder")
    func policies() throws {
        let sql = try Self.read("supabase/migrations/0034_profile_media.sql")
        for operation in ["insert", "update", "delete"] {
            #expect(sql.contains("on storage.objects for \(operation)"))
        }
        #expect(sql.components(separatedBy: "public.profile_media_owner(name) = (select auth.uid())").count - 1 == 5)
        #expect(sql.contains("not init_authorization.is_blocked_with(public.profile_media_owner(name))"))
        #expect(sql.contains("check (avatar_url is null or avatar_url ~ '^https://')"))
        #expect(sql.contains("check (banner_url is null or banner_url ~ '^https://')"))
        #expect(sql.contains("avatar_url = public.own_profile_media_url(descriptor ->> 'avatarURL')"))
        #expect(sql.contains("banner_url = public.own_profile_media_url(descriptor ->> 'bannerURL')"))
        #expect(sql.contains("revoke execute on function public.save_own_profile(jsonb) from public, anon;"))
        let test = try Self.read("supabase/tests/profile_media.sql")
        #expect(test.contains("A picture is readable across a block"))
        #expect(test.contains("Ana wrote into Bao''s folder"))
    }
}
