-- 0034: profile photos and banners other people can see (stabilization Phase 6, ADR 0036).
--
-- Until now a profile picture was a file on its owner's device, and the client stopped sending
-- those paths (they named nothing anyone else could load). This adds:
--   1. a private `profile-media` storage bucket: JPEG only (as the client declares it), 8 MB
--      (`MediaKind.maxBytes`), objects at '<owner uuid>/avatar-<random>.jpg' or
--      '<owner uuid>/banner-<random>.jpg';
--   2. storage policies: only the owner adds or removes objects, and only in their own folder; no
--      one replaces or moves an object (no UPDATE policy, so nothing moves into or out of this
--      bucket); a signed-in person reads only a picture that is someone's *current* photo or banner,
--      never across a block in either direction (as `public_profiles`, 0004); the owner reads their
--      own folder;
--   3. `profiles.avatar_url` / `banner_url` now hold an object PATH in the owner's own folder (never
--      a URL), checked by the table, and are written only by `set_own_profile_picture` (the column
--      privileges are revoked from `authenticated`; `save_own_profile` no longer touches them, so a
--      whole-profile save cannot undo a picture change). Clients build the URL from their own
--      configured project ('<project>/storage/v1/object/authenticated/profile-media/<path>'), so there is
--      no host to spoof;
--   4. a deleted account's folder is queued for the Storage cleanup (0025's queue).
--
-- Every value already in those columns is cleared: nothing legitimate existed before this bucket
-- (device paths and foreign URLs only).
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

-- Whether `object_name` is a well-formed picture of this kind ('avatar' or 'banner') in `owner`'s folder.
create function public.is_profile_media_path(object_name text, owner uuid, kind text)
returns boolean
language sql
immutable
security invoker
set search_path = ''
as $$
  select coalesce(
    public.profile_media_owner(object_name) = owner
      and kind in ('avatar', 'banner')
      and split_part(object_name, '/', 2) like kind || '-%',
    false
  );
$$;

revoke execute on function public.is_profile_media_path(text, uuid, text) from public, anon;
grant execute on function public.is_profile_media_path(text, uuid, text) to authenticated;

-- Whether `object_name` is someone's current photo or banner. `security definer` because `profiles` is
-- owner-only; it answers yes or no and reveals nothing else.
create function init_authorization.is_current_profile_media(object_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = public.profile_media_owner(object_name)
      and (p.avatar_url = object_name or p.banner_url = object_name)
  );
$$;

revoke execute on function init_authorization.is_current_profile_media(text) from public, anon, authenticated;
grant execute on function init_authorization.is_current_profile_media(text) to authenticated;

-- 2. Storage policies ---------------------------------------------------------------------------------
-- Read: the owner, their own folder; anyone signed in, only a current picture and never across a block.
create policy "profile-media: owners read their own folder"
  on storage.objects for select
  to authenticated
  using (bucket_id = 'profile-media' and public.profile_media_owner(name) = (select auth.uid()));

create policy "profile-media: current pictures readable unless blocked"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'profile-media'
    and public.profile_media_owner(name) is not null
    and init_authorization.is_current_profile_media(name)
    and not init_authorization.is_blocked_with(public.profile_media_owner(name))
  );

create policy "profile-media: owners upload to their own folder"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'profile-media'
    and public.profile_media_owner(name) = (select auth.uid())
  );

-- No UPDATE policy: a picture is never replaced in place (every save is a new name), and without one no
-- object can be moved into or out of this bucket by an update that changes `bucket_id`.

create policy "profile-media: owners remove from their own folder"
  on storage.objects for delete
  to authenticated
  using (bucket_id = 'profile-media' and public.profile_media_owner(name) = (select auth.uid()));

-- 3. Profile pictures are paths in the owner's own folder, written by one function -------------------
update public.profiles set avatar_url = null
  where avatar_url is not null and not public.is_profile_media_path(avatar_url, id, 'avatar');
update public.profiles set banner_url = null
  where banner_url is not null and not public.is_profile_media_path(banner_url, id, 'banner');

alter table public.profiles
  add constraint profiles_avatar_path_own
    check (avatar_url is null or public.is_profile_media_path(avatar_url, id, 'avatar')),
  add constraint profiles_banner_path_own
    check (banner_url is null or public.is_profile_media_path(banner_url, id, 'banner'));

comment on column public.profiles.avatar_url is
  'Object path in the profile-media bucket (<owner>/avatar-<random>.jpg), not a URL. Written only by set_own_profile_picture.';
comment on column public.profiles.banner_url is
  'Object path in the profile-media bucket (<owner>/banner-<random>.jpg), not a URL. Written only by set_own_profile_picture.';

-- Nobody writes these columns directly (0024 granted per-column INSERT/UPDATE).
revoke insert (avatar_url, banner_url), update (avatar_url, banner_url) on table public.profiles from authenticated;

-- Sets or clears one picture of the caller's own profile and nothing else. False when the path is not
-- a picture of that kind in the caller's own folder.
create function public.set_own_profile_picture(kind text, object_path text)
returns boolean
language sql
security definer
set search_path = ''
as $$
  with saved as (
    update public.profiles set
      avatar_url = case when kind = 'avatar' then object_path else avatar_url end,
      banner_url = case when kind = 'banner' then object_path else banner_url end
    where id = (select auth.uid())
      and kind in ('avatar', 'banner')
      and (object_path is null or public.is_profile_media_path(object_path, (select auth.uid()), kind))
    returning id
  )
  select exists (select 1 from saved);
$$;

revoke execute on function public.set_own_profile_picture(text, text) from public, anon;
grant execute on function public.set_own_profile_picture(text, text) to authenticated;

-- Same as 0005, without the picture columns: a whole-profile save never changes a picture.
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

-- 4. A deleted account's pictures go to the Storage cleanup queue (0025) -----------------------------
create function init_account_deletion.queue_profile_media()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into init_account_deletion.storage_cleanup_queue (bucket_id, path_prefix)
  values ('profile-media', old.id::text || '/')
  on conflict do nothing;
  return old;
end;
$$;

revoke execute on function init_account_deletion.queue_profile_media() from public, anon, authenticated;

create trigger init_account_deletion_queue_profile_media
  before delete on auth.users
  for each row execute function init_account_deletion.queue_profile_media();
