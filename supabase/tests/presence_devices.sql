-- Presence across devices (migration 0010): what friends see, when it fades, who sees nothing.
-- Run on a disposable local database only.
begin;

insert into auth.users (id) values
  ('a1000000-0000-4000-8000-00000000000a'),
  ('b1000000-0000-4000-8000-00000000000b'),
  ('c1000000-0000-4000-8000-00000000000c');

-- A and B are friends. C is not.
insert into public.friendships (requester_id, recipient_id, accepted_at)
values ('a1000000-0000-4000-8000-00000000000a', 'b1000000-0000-4000-8000-00000000000b', now());

set local role authenticated;

-- A shares presence. The phone reports focusing, the iPad has gone offline.
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if not public.set_friend_presence_sharing(true) then raise exception 'sharing could not be turned on'; end if;
  if not public.publish_device_presence('focusing', 'phone-1111-aaaa') then raise exception 'phone report refused'; end if;
  if not public.publish_device_presence('offline', 'ipad-2222-bbbb') then raise exception 'iPad report refused'; end if;
  if public.publish_device_presence('busy', 'phone-1111-aaaa') then raise exception 'a fifth status was accepted'; end if;
  if public.publish_device_presence('online', 'x') then raise exception 'a malformed device id was accepted'; end if;
end;
$$;

-- B sees A as focusing: the device that went offline does not hide the one still focusing.
select set_config('request.jwt.claim.sub', 'b1000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if (select status from public.list_friend_presence() where "userID" = 'a1000000-0000-4000-8000-00000000000a') <> 'focusing' then
    raise exception 'a friend should see focusing from the phone';
  end if;
  if exists (select from public.friend_presence_devices) then
    raise exception 'a friend can read device rows directly';
  end if;
end;
$$;

-- C, who is not a friend, sees nothing.
select set_config('request.jwt.claim.sub', 'c1000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if exists (select from public.list_friend_presence()) then
    raise exception 'presence is visible to a non-friend';
  end if;
end;
$$;

-- The phone stops reporting. Three minutes later A reads as away, six minutes later as offline.
reset role;
update public.friend_presence_devices set updated_at = now() - interval '3 minutes';
update public.friend_presence set updated_at = now() - interval '3 minutes';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b1000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if (select status from public.list_friend_presence() where "userID" = 'a1000000-0000-4000-8000-00000000000a') <> 'away' then
    raise exception 'a device silent for three minutes should read as away';
  end if;
end;
$$;
reset role;
update public.friend_presence_devices set updated_at = now() - interval '6 minutes';
update public.friend_presence set updated_at = now() - interval '6 minutes';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b1000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if (select status from public.list_friend_presence() where "userID" = 'a1000000-0000-4000-8000-00000000000a') <> 'offline' then
    raise exception 'a device silent for six minutes should read as offline';
  end if;
end;
$$;

-- A turns sharing off: friends see nothing, and every device report is forgotten.
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-00000000000a', true);
do $$
begin
  perform public.publish_device_presence('online', 'phone-1111-aaaa');
  perform public.set_friend_presence_sharing(false);
  if exists (select from public.friend_presence_devices) then
    raise exception 'device reports outlived turning sharing off';
  end if;
  if public.publish_device_presence('online', 'phone-1111-aaaa') then
    raise exception 'a report was stored while sharing is off';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'b1000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if exists (select from public.list_friend_presence()) then
    raise exception 'presence is visible after sharing was turned off';
  end if;
end;
$$;

-- Sharing back on, and then B blocks A: B no longer sees A.
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-00000000000a', true);
do $$
begin
  perform public.set_friend_presence_sharing(true);
  perform public.publish_device_presence('online', 'phone-1111-aaaa');
end;
$$;
select set_config('request.jwt.claim.sub', 'b1000000-0000-4000-8000-00000000000b', true);
insert into public.user_blocks (blocker_id, blocked_id)
values ('b1000000-0000-4000-8000-00000000000b', 'a1000000-0000-4000-8000-00000000000a');
do $$
begin
  if exists (select from public.list_friend_presence()) then
    raise exception 'a blocked friend''s presence is visible';
  end if;
end;
$$;

reset role;
set local role anon;
do $$
begin
  begin
    perform public.list_friend_presence();
    raise exception 'the anonymous role can list presence';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

reset role;
rollback;
\echo 'presence_devices: all checks passed'
