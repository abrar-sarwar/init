-- Circle identity: the community's picture. Separate from the living pod, which is drawn from
-- real members. NOT applied to any hosted project without approval.
-- Rollback: drop the columns, the guard trigger, the admin policy and the storage objects/policies.

alter table public.circles
  add column identity_kind text not null default 'default'
    constraint circles_identity_kind_check check (identity_kind in ('default', 'image', 'emblem', 'initials')),
  -- Object path inside the private `circle-avatars` bucket: '<circle_id>/<uuid>.jpg'.
  add column avatar_path text
    constraint circles_avatar_path_check check (avatar_path is null or avatar_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|png)$'),
  -- Stable ids from InItCore.CircleEmblemCatalog; unknown ids render the default emblem.
  add column emblem_id text
    constraint circles_emblem_id_check check (emblem_id is null or char_length(emblem_id) <= 32),
  add column background_color_id text
    constraint circles_background_color_check check (background_color_id is null or char_length(background_color_id) <= 32),
  add column foreground_color_id text
    constraint circles_foreground_color_check check (foreground_color_id is null or char_length(foreground_color_id) <= 32),
  add column pattern_id text
    constraint circles_pattern_id_check check (pattern_id is null or char_length(pattern_id) <= 32),
  add column initials text
    constraint circles_initials_check check (initials is null or char_length(initials) between 1 and 3),
  add constraint circles_image_needs_path check (identity_kind <> 'image' or avatar_path is not null),
  -- A circle can only point at objects in its own folder.
  add constraint circles_avatar_in_own_folder check (avatar_path is null or split_part(avatar_path, '/', 1) = id::text);

comment on column public.circles.identity_kind is
  'default: InIt pea-pod emblem. image: uploaded photo at avatar_path. emblem: customised vector emblem. initials: generated from name.';

-- Existing circles keep their rows and memberships. Emoji identities never existed server-side,
-- so every current circle starts on the default pea-pod emblem (the column default).

-- Admins may edit identity only. Owners keep full update rights via the existing policy.
create policy "circles: admins update identity"
  on public.circles for update
  to authenticated
  using (public.is_circle_admin(id))
  with check (public.is_circle_admin(id));

-- Admins may change only what the owner has delegated: name, tagline and the picture. Everything
-- else on the row (owner, visibility, categories, message of the day, ...) stays owner-only.
-- Written as a whitelist so a column added later is owner-only until someone decides otherwise.
-- Only the `authenticated` role is restricted; service-side maintenance is not.
create or replace function public.guard_circle_admin_updates()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  delegated constant text[] := array[
    'name', 'tagline', 'updated_at',
    'identity_kind', 'avatar_path', 'emblem_id', 'background_color_id', 'foreground_color_id', 'pattern_id', 'initials'
  ];
begin
  if current_user = 'authenticated' and (select auth.uid()) is distinct from old.owner_id then
    if (to_jsonb(new) - delegated) is distinct from (to_jsonb(old) - delegated) then
      raise exception 'circle admins may only change the name, description and picture'
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger circles_guard_admin_updates
  before update on public.circles
  for each row execute function public.guard_circle_admin_updates();

-- Storage: private bucket, 2 MB, JPEG/PNG only. Object path starts with the circle id.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('circle-avatars', 'circle-avatars', false, 2097152, array['image/jpeg', 'image/png'])
on conflict (id) do update
  set public = false, file_size_limit = 2097152, allowed_mime_types = array['image/jpeg', 'image/png'];

-- Object paths are '<circle uuid>/<file>'. Anything else is refused rather than cast.
create or replace function public.can_manage_circle_avatar(object_name text)
returns boolean
language sql
stable
security invoker
set search_path = ''
as $$
  select case
    when (storage.foldername(object_name))[1] ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then public.is_circle_admin(((storage.foldername(object_name))[1])::uuid)
    else false
  end;
$$;

revoke execute on function public.can_manage_circle_avatar(text) from public, anon;
grant execute on function public.can_manage_circle_avatar(text) to authenticated;

-- Read: anyone who can see the circle row (discoverable circles, or members of private ones).
create policy "circle-avatars: readable where the circle is visible"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'circle-avatars'
    and exists (
      select 1 from public.circles c
      where c.id::text = (storage.foldername(objects.name))[1]
        and (c.owner_id = (select auth.uid()) or c.visibility in ('public', 'request_only') or public.is_circle_member(c.id))
    )
  );

create policy "circle-avatars: admins upload"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'circle-avatars'
    and public.can_manage_circle_avatar(name)
  );

create policy "circle-avatars: admins replace"
  on storage.objects for update
  to authenticated
  using (bucket_id = 'circle-avatars' and public.can_manage_circle_avatar(name))
  with check (bucket_id = 'circle-avatars' and public.can_manage_circle_avatar(name));

create policy "circle-avatars: admins remove"
  on storage.objects for delete
  to authenticated
  using (bucket_id = 'circle-avatars' and public.can_manage_circle_avatar(name));
