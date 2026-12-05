-- Run with psql -X -v ON_ERROR_STOP=1 against a disposable local database
-- after applying all migrations (through 0034). A failed assertion raises an error.
begin;

insert into auth.users (id, raw_user_meta_data) values
  ('a0000000-0001-4000-8000-0000000000a1', '{"display_name": "Ana"}'),
  ('b0000000-0002-4000-8000-0000000000b2', '{"display_name": "Bao"}'),
  ('c0000000-0003-4000-8000-0000000000c3', '{"display_name": "Cy"}'),
  ('d0000000-0004-4000-8000-0000000000d4', '{"display_name": "Dee"}');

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

-- Object names: only '<uuid>/(avatar|banner)-<random>.jpg'; the kind must match the column.
do $$
begin
  if public.profile_media_owner('a0000000-0001-4000-8000-0000000000a1/avatar-abcdEF12_-.jpg') <> 'a0000000-0001-4000-8000-0000000000a1'
    or public.profile_media_owner('a0000000-0001-4000-8000-0000000000a1/banner-abcdef1234.jpg') is null
    or public.profile_media_owner('a0000000-0001-4000-8000-0000000000a1/other-abcdef1234.jpg') is not null
    or public.profile_media_owner('a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.png') is not null
    or public.profile_media_owner('a0000000-0001-4000-8000-0000000000a1/../b/avatar-abcdef1234.jpg') is not null
    or public.profile_media_owner('not-a-uuid/avatar-abcdef1234.jpg') is not null
    or public.is_profile_media_path('a0000000-0001-4000-8000-0000000000a1/banner-abcdef1234.jpg', 'a0000000-0001-4000-8000-0000000000a1', 'avatar')
    or not public.is_profile_media_path('a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg', 'a0000000-0001-4000-8000-0000000000a1', 'avatar') then
    raise exception 'profile media path rules accept a malformed name';
  end if;
end;
$$;

-- Cy blocks Ana.
insert into public.user_blocks (blocker_id, blocked_id)
values ('c0000000-0003-4000-8000-0000000000c3', 'a0000000-0001-4000-8000-0000000000a1');

set local role authenticated;

-- Ana uploads into her own folder; she cannot write into Bao's, nor a malformed name.
select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-0000000000a1', true);
insert into storage.objects (bucket_id, name, owner) values
  ('profile-media', 'a0000000-0001-4000-8000-0000000000a1/avatar-oldoldold1.jpg', 'a0000000-0001-4000-8000-0000000000a1'),
  ('profile-media', 'a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg', 'a0000000-0001-4000-8000-0000000000a1');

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

-- Pictures are set through set_own_profile_picture only, as paths in the caller's own folder.
do $$
declare
  own constant text := 'a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg';
begin
  if not public.set_own_profile_picture('avatar', own) then
    raise exception 'set_own_profile_picture refused the owner''s own path';
  end if;
  -- (A separate statement: one that also calls the function would read the row as it was before.)
  if (select avatar_url from public.profiles where id = auth.uid()) is distinct from own then
    raise exception 'The owner cannot set her own picture path';
  end if;
  -- Spoofed hosts, a victim's path, the wrong kind and a URL are all refused.
  if public.set_own_profile_picture('avatar', 'https://attacker.example/storage/v1/object/authenticated/profile-media/' || own)
    or public.set_own_profile_picture('avatar', 'https://project.supabase.co@attacker.example/storage/v1/object/authenticated/profile-media/' || own)
    or public.set_own_profile_picture('avatar', 'b0000000-0002-4000-8000-0000000000b2/avatar-abcdef1234.jpg')
    or public.set_own_profile_picture('banner', own)
    or public.set_own_profile_picture('avatar', 'file:///var/mobile/a.jpg')
    or public.set_own_profile_picture('bio', own) then
    raise exception 'set_own_profile_picture accepted a foreign host, a victim''s path, the wrong kind or a URL';
  end if;
  if (select avatar_url from public.profiles where id = auth.uid()) is distinct from own then
    raise exception 'A refused call changed the picture';
  end if;
end;
$$;

-- A direct write of the picture columns is refused, whatever the value.
do $$
begin
  begin
    update public.profiles set avatar_url = 'b0000000-0002-4000-8000-0000000000b2/avatar-abcdef1234.jpg' where id = auth.uid();
    raise exception 'A direct PATCH of avatar_url was allowed';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.profiles set banner_url = 'https://attacker.example/pixel.jpg' where id = auth.uid();
    raise exception 'A direct PATCH of banner_url was allowed';
  exception when insufficient_privilege then null;
  end;
end;
$$;

-- A whole-profile save does not touch the pictures (so it cannot undo a concurrent picture change).
do $$
begin
  perform public.save_own_profile(jsonb_build_object(
    'id', 'a0000000-0001-4000-8000-0000000000a1', 'handle', 'ana_pics', 'displayName', 'Ana',
    'avatarURL', 'https://attacker.example/x.jpg', 'interests', '[]'::jsonb));
  if (select avatar_url from public.profiles where id = auth.uid()) is distinct from
     'a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg' then
    raise exception 'save_own_profile changed the picture';
  end if;
end;
$$;

-- Bao reads Ana's current picture, but not her old one, and listing her folder shows only the current one.
-- He cannot remove it. Cy (who blocked Ana) reads nothing.
select set_config('request.jwt.claim.sub', 'b0000000-0002-4000-8000-0000000000b2', true);
do $$
begin
  if not exists (select from storage.objects where bucket_id = 'profile-media' and name = 'a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg') then
    raise exception 'A signed-in person cannot read a current profile picture';
  end if;
  if exists (select from storage.objects where bucket_id = 'profile-media' and name = 'a0000000-0001-4000-8000-0000000000a1/avatar-oldoldold1.jpg') then
    raise exception 'An old, replaced picture is readable by others';
  end if;
  if (select count(*) from storage.objects where bucket_id = 'profile-media' and name not like 'b0000000-0002-4000-8000-0000000000b2/%') <> 1 then
    raise exception 'Listing the bucket shows more than current pictures';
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

-- Dee has no picture and nothing of hers is listable; after she sets one, only that one is.
select set_config('request.jwt.claim.sub', 'd0000000-0004-4000-8000-0000000000d4', true);
insert into storage.objects (bucket_id, name, owner) values
  ('profile-media', 'd0000000-0004-4000-8000-0000000000d4/banner-orphanorphan.jpg', 'd0000000-0004-4000-8000-0000000000d4');
select set_config('request.jwt.claim.sub', 'b0000000-0002-4000-8000-0000000000b2', true);
do $$
begin
  if exists (select from storage.objects where name like 'd0000000-0004-4000-8000-0000000000d4/%') then
    raise exception 'An object that is nobody''s current picture is readable';
  end if;
end;
$$;

-- Ana still has both her objects (Bao's delete removed nothing); she can remove them herself.
select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-0000000000a1', true);
do $$
begin
  if (select count(*) from storage.objects where bucket_id = 'profile-media' and name like 'a0000000-0001-4000-8000-0000000000a1/%') <> 2 then
    raise exception 'Someone else removed Ana''s picture, or Ana cannot read her own folder';
  end if;
end;
$$;
delete from storage.objects where bucket_id = 'profile-media' and name like 'a0000000-0001-4000-8000-0000000000a1/%';
do $$
begin
  if exists (select from storage.objects where bucket_id = 'profile-media' and name like 'a0000000-0001-4000-8000-0000000000a1/%') then
    raise exception 'The owner cannot remove her own picture';
  end if;
end;
$$;

-- No object is replaced, renamed or moved out of the bucket by an update, even by its owner.
select set_config('request.jwt.claim.sub', 'd0000000-0004-4000-8000-0000000000d4', true);
update storage.objects set bucket_id = 'circle-avatars' where bucket_id = 'profile-media';
update storage.objects set name = 'd0000000-0004-4000-8000-0000000000d4/avatar-renamedren.jpg' where bucket_id = 'profile-media';
do $$
begin
  if not exists (
    select from storage.objects
    where bucket_id = 'profile-media' and name = 'd0000000-0004-4000-8000-0000000000d4/banner-orphanorphan.jpg'
  ) then
    raise exception 'An object was moved or renamed by an update';
  end if;
end;
$$;

reset role;

-- The table refuses anything but the row's own path of the right kind, however it is written.
do $$
begin
  begin
    update public.profiles set avatar_url = 'https://attacker.example/pixel.jpg' where id = 'a0000000-0001-4000-8000-0000000000a1';
    raise exception 'A URL was stored as a picture';
  exception when check_violation then null;
  end;
  begin
    update public.profiles set avatar_url = 'b0000000-0002-4000-8000-0000000000b2/avatar-abcdef1234.jpg' where id = 'a0000000-0001-4000-8000-0000000000a1';
    raise exception 'Another person''s path was stored as a picture';
  exception when check_violation then null;
  end;
end;
$$;

-- Deleting an account queues its folder for the Storage cleanup.
delete from auth.users where id = 'd0000000-0004-4000-8000-0000000000d4';
do $$
begin
  if not exists (
    select from init_account_deletion.storage_cleanup_queue
    where bucket_id = 'profile-media' and path_prefix = 'd0000000-0004-4000-8000-0000000000d4/'
  ) then
    raise exception 'A deleted account''s profile-media folder was not queued';
  end if;
end;
$$;

rollback;
