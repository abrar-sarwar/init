-- 0034: profile photos and banners other people can see (stabilization Phase 6, ADR 0036).
--
-- Until now a profile picture was a file on its owner's device, and the client stopped sending
-- those paths (they named nothing anyone else could load). This adds:
--   1. a private `profile-media` storage bucket: JPEG only, 8 MB (`MediaKind.maxBytes`), objects
--      at '<owner uuid>/avatar-<random>.jpg' or '<owner uuid>/banner-<random>.jpg';
--   2. storage policies: only the owner writes, replaces or removes objects in their own folder;
--      any signed-in person may read, except across a block in either direction (the same rule
--      `public_profiles` applies since 0004);
--   3. an https check on `profiles.avatar_url` / `banner_url`: `save_own_profile` stores only an
--      https URL in the caller's own `profile-media` folder (anything else is saved as no picture),
--      and a table constraint accepts only null or https.
--
-- Existing rows holding a device path (`file://...`, written by older clients) are cleared first:
-- nobody but the owner's device could load them, and the owner's device keeps its own copy.
--
-- NOT applied to any database, local or hosted. Applying it is a deploy and needs approval.

-- 1. Bucket ------------------------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('profile-media', 'profile-media', false, 8388608, array['image/jpeg'])
on conflict (id) do update
  set public = false, file_size_limit = 8388608, allowed_mime_types = array['image/jpeg'];

-- Object names are '<owner uuid>/(avatar|banner)-<random>.jpg'. Anything else is refused rather than cast.
create function public.profile_media_owner(object_name text)
returns uuid
language sql
immutable
security invoker
set search_path = ''
as $$
  select case
    when object_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/(avatar|banner)-[A-Za-z0-9_-]{8,64}\.jpg$'
      then (split_part(object_name, '/', 1))::uuid
    else null
  end;
$$;

revoke execute on function public.profile_media_owner(text) from public, anon;
grant execute on function public.profile_media_owner(text) to authenticated;

-- 2. Storage policies ---------------------------------------------------------------------------------
-- Read: any signed-in person, but never across a block in either direction (as `public_profiles`).
create policy "profile-media: readable unless blocked"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'profile-media'
    and public.profile_media_owner(name) is not null
    and (
      public.profile_media_owner(name) = (select auth.uid())
      or not init_authorization.is_blocked_with(public.profile_media_owner(name))
    )
  );

create policy "profile-media: owners upload to their own folder"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'profile-media'
    and public.profile_media_owner(name) = (select auth.uid())
  );

create policy "profile-media: owners replace in their own folder"
  on storage.objects for update
  to authenticated
  using (bucket_id = 'profile-media' and public.profile_media_owner(name) = (select auth.uid()))
  with check (bucket_id = 'profile-media' and public.profile_media_owner(name) = (select auth.uid()));

create policy "profile-media: owners remove from their own folder"
  on storage.objects for delete
  to authenticated
  using (bucket_id = 'profile-media' and public.profile_media_owner(name) = (select auth.uid()));

-- 3. Only https picture URLs on a profile -------------------------------------------------------------
update public.profiles set avatar_url = null where avatar_url is not null and avatar_url !~ '^https://';
update public.profiles set banner_url = null where banner_url is not null and banner_url !~ '^https://';

alter table public.profiles
  add constraint profiles_avatar_url_https check (avatar_url is null or avatar_url ~ '^https://'),
  add constraint profiles_banner_url_https check (banner_url is null or banner_url ~ '^https://');

-- A picture URL the caller may save: https, in the caller's own profile-media folder. Anything else is no picture.
create function public.own_profile_media_url(candidate text)
returns text
language sql
stable
security invoker
set search_path = ''
as $$
  select case
    when candidate ~ '^https://[^/]+/storage/v1/object/authenticated/profile-media/'
      and public.profile_media_owner(
        regexp_replace(candidate, '^https://[^/]+/storage/v1/object/authenticated/profile-media/', '')
      ) = (select auth.uid())
      then candidate
    else null
  end;
$$;

revoke execute on function public.own_profile_media_url(text) from public, anon;
grant execute on function public.own_profile_media_url(text) to authenticated;

-- Same as 0005, except the picture URLs go through own_profile_media_url.
create or replace function public.save_own_profile(descriptor jsonb)
returns boolean
language sql
security invoker
set search_path = ''
as $$
  with saved as (
    update public.profiles set
      handle = descriptor ->> 'handle',
      display_name = descriptor ->> 'displayName',
      bio = descriptor ->> 'bio',
      avatar_url = public.own_profile_media_url(descriptor ->> 'avatarURL'),
      banner_url = public.own_profile_media_url(descriptor ->> 'bannerURL'),
      theme_id = descriptor ->> 'themeID',
      interests = array(select jsonb_array_elements_text(descriptor -> 'interests')),
      participation = descriptor ->> 'participation',
      onboarding_completed_at = (descriptor ->> 'onboardingCompletedAt')::timestamptz,
      milo_appearance = descriptor -> 'miloAppearance',
      shows_milo_to_others = coalesce((descriptor ->> 'showsMiloToOthers')::boolean, true)
    where id = (select auth.uid()) and id = (descriptor ->> 'id')::uuid
    returning id
  )
  select exists (select 1 from saved);
$$;

revoke execute on function public.save_own_profile(jsonb) from public, anon;
grant execute on function public.save_own_profile(jsonb) to authenticated;
