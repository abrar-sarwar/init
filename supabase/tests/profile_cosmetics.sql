-- Profile cosmetics (migration 0024): frames and banners are equipped only from the caller's own inventory, through
-- one function; only authorised viewers see them; blocked pairs, strangers and private health-derived items never do.
-- Run on a disposable local database after applying every migration:
--   psql -X -v ON_ERROR_STOP=1 -f supabase/tests/profile_cosmetics.sql
begin;

insert into auth.users (id) values
  ('a2400000-0000-4000-8000-00000000000a'), -- owner
  ('b2400000-0000-4000-8000-00000000000b'), -- accepted friend
  ('c2400000-0000-4000-8000-00000000000c'), -- shares a circle with the owner
  ('d2400000-0000-4000-8000-00000000000d'), -- stranger
  ('e2400000-0000-4000-8000-00000000000e'); -- friend who blocked the owner

insert into public.friendships (requester_id, recipient_id, accepted_at) values
  ('a2400000-0000-4000-8000-00000000000a', 'b2400000-0000-4000-8000-00000000000b', now()),
  ('a2400000-0000-4000-8000-00000000000a', 'e2400000-0000-4000-8000-00000000000e', now());
insert into public.user_blocks (blocker_id, blocked_id) values
  ('e2400000-0000-4000-8000-00000000000e', 'a2400000-0000-4000-8000-00000000000a');
insert into public.circles (id, owner_id, name, visibility) values
  ('f2400000-0000-4000-8000-000000000001', 'c2400000-0000-4000-8000-00000000000c', 'Mates', 'private');
-- The circle's owner admits the member (the membership trigger needs the owner as caller).
select set_config('request.jwt.claim.sub', 'c2400000-0000-4000-8000-00000000000c', true);
insert into public.circle_members (circle_id, user_id) values
  ('f2400000-0000-4000-8000-000000000001', 'a2400000-0000-4000-8000-00000000000a')
  on conflict do nothing;

-- A frame that comes from a health-derived achievement (a test-only definition), and the owner's holdings.
insert into public.reward_definitions (id, kind, name, rarity, source_type, source_ref) values
  ('profileframe:steps', 'profileframe', 'Steps frame', 'rare', 'achievement', 'road-runner');
insert into public.cosmetic_inventory (user_id, cosmetic_ref, source_type, source_ref, grant_key) values
  ('a2400000-0000-4000-8000-00000000000a', 'profileframe:leaf', 'growth', '3', 'grant:profileframe:leaf:growth:3'),
  ('a2400000-0000-4000-8000-00000000000a', 'profilebanner:meadow', 'growth', '4', 'grant:profilebanner:meadow:growth:4'),
  ('a2400000-0000-4000-8000-00000000000a', 'profileframe:steps', 'achievement', 'road-runner', 'grant:profileframe:steps:achievement:road-runner');
insert into public.user_achievements (user_id, achievement_id, unlocked_at, definition_version, visibility, idempotency_key) values
  ('a2400000-0000-4000-8000-00000000000a', 'road-runner', now(), 1, 'private', 'unlock:road-runner');

set local role authenticated;

-- No direct client write of the cosmetic columns, and the function refuses what is not owned.
select set_config('request.jwt.claim.sub', 'a2400000-0000-4000-8000-00000000000a', true);
do $$
declare
  refused boolean := false;
begin
  begin
    update public.profiles set equipped_frame_id = 'profileframe:leaf' where id = auth.uid();
  exception when insufficient_privilege then
    refused := true;
  end;
  if not refused then raise exception 'a client could write equipped_frame_id directly'; end if;
  refused := false;
  begin
    update public.profiles set equipped_banner_id = 'profilebanner:meadow' where id = auth.uid();
  exception when insufficient_privilege then
    refused := true;
  end;
  if not refused then raise exception 'a client could write equipped_banner_id directly'; end if;
  -- the other columns are still writable by their owner
  update public.profiles set bio = 'hello' where id = auth.uid();
  if not exists (select 1 from public.profiles where id = auth.uid() and bio = 'hello') then
    raise exception 'the owner lost write access to ordinary profile columns';
  end if;
  if public.set_profile_cosmetics('profileframe:bloom', null) then raise exception 'an unowned frame was equipped'; end if;
  if public.set_profile_cosmetics(null, 'profilebanner:grove') then raise exception 'an unowned banner was equipped'; end if;
  if public.set_profile_cosmetics('profilebanner:meadow', null) then raise exception 'a banner was equipped as a frame'; end if;
  if public.set_profile_cosmetics('hat:crown', null) then raise exception 'a non-profile reward was equipped'; end if;
  if exists (select 1 from public.profiles where id = auth.uid() and (equipped_frame_id is not null or equipped_banner_id is not null)) then
    raise exception 'a refused call changed the profile';
  end if;
  -- one bad id refuses the whole call
  if public.set_profile_cosmetics('profileframe:leaf', 'profilebanner:grove') then raise exception 'a partly unowned request was stored'; end if;
  if exists (select 1 from public.profiles where id = auth.uid() and equipped_frame_id is not null) then
    raise exception 'a partly refused call changed the profile';
  end if;
end;
$$;

-- Equipping owned items works.
do $$
begin
  if not public.set_profile_cosmetics('profileframe:leaf', 'profilebanner:meadow') then raise exception 'equipping owned items failed'; end if;
  if not exists (select 1 from public.profiles where id = auth.uid()
      and equipped_frame_id = 'profileframe:leaf' and equipped_banner_id = 'profilebanner:meadow') then
    raise exception 'the equipped ids were not stored';
  end if;
end;
$$;

-- Authorised viewers see them: a friend, someone in a shared circle.
select set_config('request.jwt.claim.sub', 'b2400000-0000-4000-8000-00000000000b', true);
do $$
begin
  if not exists (select 1 from public.public_profiles where id = 'a2400000-0000-4000-8000-00000000000a'
      and equipped_frame_id = 'profileframe:leaf' and equipped_banner_id = 'profilebanner:meadow') then
    raise exception 'a friend does not see the cosmetics';
  end if;
  if not exists (select 1 from public.list_friend_connections()
      where person ->> 'equippedFrameID' = 'profileframe:leaf' and status = 'friends') then
    raise exception 'the friends list does not carry the friend''s frame';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'c2400000-0000-4000-8000-00000000000c', true);
do $$
begin
  if not exists (select 1 from public.public_profiles where id = 'a2400000-0000-4000-8000-00000000000a'
      and equipped_frame_id = 'profileframe:leaf') then
    raise exception 'a circle member does not see the cosmetics';
  end if;
end;
$$;

-- A stranger sees the profile row but no cosmetics; a blocked viewer sees nothing at all.
select set_config('request.jwt.claim.sub', 'd2400000-0000-4000-8000-00000000000d', true);
do $$
begin
  if not exists (select 1 from public.public_profiles where id = 'a2400000-0000-4000-8000-00000000000a'
      and equipped_frame_id is null and equipped_banner_id is null) then
    raise exception 'a stranger saw cosmetics (or the profile row vanished)';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'e2400000-0000-4000-8000-00000000000e', true);
do $$
begin
  if exists (select 1 from public.public_profiles where id = 'a2400000-0000-4000-8000-00000000000a') then
    raise exception 'a blocked pair can still see the profile';
  end if;
  if exists (select 1 from public.list_friend_connections() where person ->> 'equippedFrameID' is not null) then
    raise exception 'a blocked friend still receives the frame';
  end if;
end;
$$;

-- A pending friend request is not authorisation.
reset role;
insert into public.friendships (requester_id, recipient_id) values
  ('d2400000-0000-4000-8000-00000000000d', 'a2400000-0000-4000-8000-00000000000a');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'd2400000-0000-4000-8000-00000000000d', true);
do $$
begin
  if exists (select 1 from public.public_profiles where id = 'a2400000-0000-4000-8000-00000000000a' and equipped_frame_id is not null)
    or exists (select 1 from public.list_friend_connections() where person ->> 'equippedFrameID' is not null) then
    raise exception 'a pending request exposed the cosmetics';
  end if;
end;
$$;

-- A health-derived, private reward is owned and wearable by its owner but never exposed to others.
select set_config('request.jwt.claim.sub', 'a2400000-0000-4000-8000-00000000000a', true);
do $$
begin
  if not public.set_profile_cosmetics('profileframe:steps', 'profilebanner:meadow') then
    raise exception 'the owner could not wear a frame they own';
  end if;
  if not exists (select 1 from public.public_profiles where id = auth.uid() and equipped_frame_id = 'profileframe:steps') then
    raise exception 'the owner does not see their own health-derived frame';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'b2400000-0000-4000-8000-00000000000b', true);
do $$
begin
  if not exists (select 1 from public.public_profiles where id = 'a2400000-0000-4000-8000-00000000000a'
      and equipped_frame_id is null and equipped_banner_id = 'profilebanner:meadow') then
    raise exception 'a private health-derived frame reached a friend';
  end if;
end;
$$;
-- Sharing the achievement publishes it.
reset role;
update public.user_achievements set visibility = 'friends' where user_id = 'a2400000-0000-4000-8000-00000000000a';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b2400000-0000-4000-8000-00000000000b', true);
do $$
begin
  if not exists (select 1 from public.public_profiles where id = 'a2400000-0000-4000-8000-00000000000a'
      and equipped_frame_id = 'profileframe:steps') then
    raise exception 'a shared health-derived frame is still hidden';
  end if;
end;
$$;

-- Unequip clears both.
select set_config('request.jwt.claim.sub', 'a2400000-0000-4000-8000-00000000000a', true);
do $$
begin
  if not public.set_profile_cosmetics(null, null) then raise exception 'unequip failed'; end if;
  if exists (select 1 from public.profiles where id = auth.uid() and (equipped_frame_id is not null or equipped_banner_id is not null)) then
    raise exception 'unequip left an id behind';
  end if;
  if not public.set_profile_cosmetics('profileframe:leaf', 'profilebanner:meadow') then raise exception 're-equip failed'; end if;
end;
$$;

-- Ownership removed (a revoked grant) clears the stored id and hides it from everyone.
reset role;
delete from public.cosmetic_inventory where user_id = 'a2400000-0000-4000-8000-00000000000a' and cosmetic_ref = 'profileframe:leaf';
do $$
begin
  if exists (select 1 from public.profiles where id = 'a2400000-0000-4000-8000-00000000000a' and equipped_frame_id is not null)
    or not exists (select 1 from public.profiles where id = 'a2400000-0000-4000-8000-00000000000a' and equipped_banner_id = 'profilebanner:meadow') then
    raise exception 'removing ownership did not clear exactly that frame';
  end if;
end;
$$;
-- Even if a stale id were stored, a viewer never sees something the owner no longer holds.
update public.profiles set equipped_banner_id = 'profilebanner:grove' where id = 'a2400000-0000-4000-8000-00000000000a';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b2400000-0000-4000-8000-00000000000b', true);
do $$
begin
  if exists (select 1 from public.public_profiles where id = 'a2400000-0000-4000-8000-00000000000a' and equipped_banner_id is not null) then
    raise exception 'a stored but unowned banner was exposed';
  end if;
end;
$$;

-- Anonymous callers cannot call the function.
reset role;
set local role anon;
do $$
declare
  refused boolean := false;
begin
  begin
    perform public.set_profile_cosmetics(null, null);
  exception when insufficient_privilege then
    refused := true;
  end;
  if not refused then raise exception 'anon can call set_profile_cosmetics'; end if;
end;
$$;
reset role;

-- Account deletion cascades.
delete from auth.users where id = 'a2400000-0000-4000-8000-00000000000a';
do $$
begin
  if exists (select 1 from public.profiles where id = 'a2400000-0000-4000-8000-00000000000a')
    or exists (select 1 from public.cosmetic_inventory where user_id = 'a2400000-0000-4000-8000-00000000000a') then
    raise exception 'account deletion left cosmetic rows behind';
  end if;
end;
$$;

rollback;
