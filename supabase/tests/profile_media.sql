-- Run with psql -X -v ON_ERROR_STOP=1 against a disposable local database
-- after applying all migrations (through 0034). A failed assertion raises an error.
begin;

insert into auth.users (id, raw_user_meta_data) values
  ('a0000000-0001-4000-8000-0000000000a1', '{"display_name": "Ana"}'),
  ('b0000000-0002-4000-8000-0000000000b2', '{"display_name": "Bao"}'),
  ('c0000000-0003-4000-8000-0000000000c3', '{"display_name": "Cy"}');

-- The bucket: private, 8 MB, JPEG only.
do $$
begin
  if not exists (
    select from storage.buckets
    where id = 'profile-media' and public = false and file_size_limit = 8388608 and allowed_mime_types = array['image/jpeg']
  ) then
    raise exception 'profile-media bucket is not private, 8 MB, JPEG only';
  end if;
end;
$$;

-- Object names: only '<uuid>/(avatar|banner)-<random>.jpg'.
do $$
begin
  if public.profile_media_owner('a0000000-0001-4000-8000-0000000000a1/avatar-abcdEF12_-.jpg') <> 'a0000000-0001-4000-8000-0000000000a1'
    or public.profile_media_owner('a0000000-0001-4000-8000-0000000000a1/banner-abcdef1234.jpg') is null
    or public.profile_media_owner('a0000000-0001-4000-8000-0000000000a1/other-abcdef1234.jpg') is not null
    or public.profile_media_owner('a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.png') is not null
    or public.profile_media_owner('a0000000-0001-4000-8000-0000000000a1/../b/avatar-abcdef1234.jpg') is not null
    or public.profile_media_owner('not-a-uuid/avatar-abcdef1234.jpg') is not null then
    raise exception 'profile_media_owner accepts a malformed name';
  end if;
end;
$$;

-- Cy blocks Ana.
insert into public.user_blocks (blocker_id, blocked_id)
values ('c0000000-0003-4000-8000-0000000000c3', 'a0000000-0001-4000-8000-0000000000a1');

set local role authenticated;

-- Ana uploads into her own folder; she cannot write into Bao's.
select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-0000000000a1', true);
insert into storage.objects (bucket_id, name, owner)
values ('profile-media', 'a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg', 'a0000000-0001-4000-8000-0000000000a1');

do $$
begin
  begin
    insert into storage.objects (bucket_id, name, owner)
    values ('profile-media', 'b0000000-0002-4000-8000-0000000000b2/avatar-abcdef1234.jpg', 'a0000000-0001-4000-8000-0000000000a1');
    raise exception 'Ana wrote into Bao''s folder';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into storage.objects (bucket_id, name, owner)
    values ('profile-media', 'a0000000-0001-4000-8000-0000000000a1/notes-abcdef1234.jpg', 'a0000000-0001-4000-8000-0000000000a1');
    raise exception 'A malformed object name was accepted';
  exception when insufficient_privilege then null;
  end;
end;
$$;

-- Bao can read Ana's picture but not remove it; Cy (who blocked Ana) cannot read it.
select set_config('request.jwt.claim.sub', 'b0000000-0002-4000-8000-0000000000b2', true);
do $$
begin
  if not exists (select from storage.objects where bucket_id = 'profile-media' and name like 'a0000000-0001-4000-8000-0000000000a1/%') then
    raise exception 'A signed-in person cannot read a profile picture';
  end if;
end;
$$;
delete from storage.objects where bucket_id = 'profile-media';
select set_config('request.jwt.claim.sub', 'c0000000-0003-4000-8000-0000000000c3', true);
do $$
begin
  if exists (select from storage.objects where bucket_id = 'profile-media') then
    raise exception 'A picture is readable across a block';
  end if;
end;
$$;

-- Ana still has it (Bao's delete removed nothing), and she can remove it herself.
select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-0000000000a1', true);
do $$
begin
  if not exists (select from storage.objects where bucket_id = 'profile-media') then
    raise exception 'Someone else removed Ana''s picture';
  end if;
end;
$$;

-- save_own_profile keeps only an https URL in the caller's own folder.
do $$
declare
  own constant text := 'https://example.supabase.co/storage/v1/object/authenticated/profile-media/a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg';
  theirs constant text := 'https://example.supabase.co/storage/v1/object/authenticated/profile-media/b0000000-0002-4000-8000-0000000000b2/banner-abcdef1234.jpg';
  saved boolean;
begin
  saved := public.save_own_profile(jsonb_build_object(
    'id', 'a0000000-0001-4000-8000-0000000000a1', 'handle', 'ana_pics', 'displayName', 'Ana',
    'avatarURL', own, 'bannerURL', theirs, 'interests', '[]'::jsonb));
  if not saved
    or (select avatar_url from public.profiles where id = auth.uid()) is distinct from own
    or (select banner_url from public.profiles where id = auth.uid()) is not null then
    raise exception 'save_own_profile did not keep only the caller''s own https picture';
  end if;

  perform public.save_own_profile(jsonb_build_object(
    'id', 'a0000000-0001-4000-8000-0000000000a1', 'handle', 'ana_pics', 'displayName', 'Ana',
    'avatarURL', 'file:///var/mobile/a.jpg', 'bannerURL', 'https://tracker.example/pixel.jpg', 'interests', '[]'::jsonb));
  if (select avatar_url from public.profiles where id = auth.uid()) is not null
    or (select banner_url from public.profiles where id = auth.uid()) is not null then
    raise exception 'save_own_profile stored a device path or a foreign URL';
  end if;
end;
$$;

delete from storage.objects where bucket_id = 'profile-media';
do $$
begin
  if exists (select from storage.objects where bucket_id = 'profile-media') then
    raise exception 'The owner cannot remove her own picture';
  end if;
end;
$$;

reset role;

-- The table refuses a non-https URL however it is written.
do $$
begin
  begin
    update public.profiles set avatar_url = 'file:///var/mobile/a.jpg' where id = 'a0000000-0001-4000-8000-0000000000a1';
    raise exception 'A device path was stored on a profile';
  exception when check_violation then null;
  end;
end;
$$;

rollback;
