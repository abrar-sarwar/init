-- Shared focus rooms (migration 0011): who may join, server-stamped and idempotent events, privacy.
-- Run on a disposable local database only.
begin;

insert into auth.users (id) values
  ('a2000000-0000-4000-8000-00000000000a'), -- host
  ('b2000000-0000-4000-8000-00000000000b'), -- friend
  ('c2000000-0000-4000-8000-00000000000c'), -- stranger
  ('d2000000-0000-4000-8000-00000000000d'); -- friend who is then blocked

insert into public.friendships (requester_id, recipient_id, accepted_at) values
  ('a2000000-0000-4000-8000-00000000000a', 'b2000000-0000-4000-8000-00000000000b', now()),
  ('a2000000-0000-4000-8000-00000000000a', 'd2000000-0000-4000-8000-00000000000d', now());

set local role authenticated;

-- The host opens a friends room with a note, and a solo room.
select set_config('request.jwt.claim.sub', 'a2000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if not public.open_focus_room('f1000000-0000-4000-8000-000000000001', 'Lock in', 'friends', null, null, 0, 3600, 'Finance reading') then
    raise exception 'the host could not open a room';
  end if;
  if not public.open_focus_room('f1000000-0000-4000-8000-000000000001', 'Lock in', 'friends', null, null, 0, 3600, null) then
    raise exception 'opening the same room again should be accepted as a no-op';
  end if;
  perform public.open_focus_room('f2000000-0000-4000-8000-000000000002', 'Quiet', 'solo', null, null, 0, 1800, null);
  if (select count(*) from public.focus_room_events) <> 2 then
    raise exception 'each room should hold exactly the host''s one join';
  end if;
end;
$$;

-- The friend sees the friends room but not the solo one, joins late, and a retried join adds nothing.
select set_config('request.jwt.claim.sub', 'b2000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if (select count(*) from public.list_focus_rooms()) <> 1 then
    raise exception 'a friend should see the friends room only';
  end if;
  if not public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'join', 'e1000000-0000-4000-8000-000000000001', 'Swift') then
    raise exception 'a friend could not join';
  end if;
  perform public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'join', 'e1000000-0000-4000-8000-000000000001', 'Swift');
  if (select count(*) from public.list_focus_room_events('f1000000-0000-4000-8000-000000000001')
      where "userID" = 'b2000000-0000-4000-8000-00000000000b') <> 1 then
    raise exception 'a retried join was stored twice';
  end if;
  -- Pausing works, and the same pause sent twice is one pause.
  perform public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'pause', 'e2000000-0000-4000-8000-000000000002');
  perform public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'pause', 'e2000000-0000-4000-8000-000000000002');
  if (select count(*) from public.list_focus_room_events('f1000000-0000-4000-8000-000000000001') where kind = 'pause') <> 1 then
    raise exception 'a retried pause was stored twice';
  end if;
  if public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'dance', gen_random_uuid()) then
    raise exception 'an unknown event kind was accepted';
  end if;
  -- Notes are visible to people in the room; the host's goal never reached the server at all.
  if (select "sharedNote" from public.list_focus_room_notes('f1000000-0000-4000-8000-000000000001')
      where "userID" = 'a2000000-0000-4000-8000-00000000000a') <> 'Finance reading' then
    raise exception 'a participant cannot see the host''s shared note';
  end if;
  -- The friend can't pause the solo room they were never in, nor read its events.
  if public.focus_room_event('f2000000-0000-4000-8000-000000000002', 'pause', gen_random_uuid()) then
    raise exception 'an outsider paused a solo room';
  end if;
  if exists (select from public.list_focus_room_events('f2000000-0000-4000-8000-000000000002')) then
    raise exception 'an outsider can read a solo room''s events';
  end if;
end;
$$;

-- Event times are the server's: nothing a client sends can set them.
reset role;
do $$
begin
  if exists (select from public.focus_room_events where at > clock_timestamp() or at < now() - interval '1 minute') then
    raise exception 'an event carries a time that is not the server''s';
  end if;
end;
$$;
set local role authenticated;

-- A stranger sees nothing, can't join, and can't read events or notes.
select set_config('request.jwt.claim.sub', 'c2000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if exists (select from public.list_focus_rooms()) then
    raise exception 'a stranger can see rooms';
  end if;
  if public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'join', gen_random_uuid()) then
    raise exception 'a stranger joined a friends room';
  end if;
  if exists (select from public.list_focus_room_events('f1000000-0000-4000-8000-000000000001'))
     or exists (select from public.list_focus_room_notes('f1000000-0000-4000-8000-000000000001')) then
    raise exception 'a stranger can read a room';
  end if;
  begin
    insert into public.focus_room_events (id, room_id, user_id, kind)
    values (gen_random_uuid(), 'f1000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-00000000000c', 'join');
    raise exception 'events can be written directly';
  exception when insufficient_privilege then
    null;
  end;
  -- Reusing someone else's event id is refused, not credited.
  if public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'join', 'e1000000-0000-4000-8000-000000000001') then
    raise exception 'another person''s event id was accepted';
  end if;
end;
$$;

-- An invite-only room: only the invited friend may join.
select set_config('request.jwt.claim.sub', 'a2000000-0000-4000-8000-00000000000a', true);
select public.open_focus_room('f3000000-0000-4000-8000-000000000003', 'Study pair', 'invited', null,
  array['c2000000-0000-4000-8000-00000000000c']::uuid[], 0, 3600, null);
select set_config('request.jwt.claim.sub', 'b2000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if public.focus_room_event('f3000000-0000-4000-8000-000000000003', 'join', gen_random_uuid()) then
    raise exception 'a friend who was not invited joined an invite-only room';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'c2000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if not public.focus_room_event('f3000000-0000-4000-8000-000000000003', 'join', gen_random_uuid()) then
    raise exception 'the invited person could not join';
  end if;
end;
$$;

-- A friend who blocks the host can no longer see or join the host's rooms.
select set_config('request.jwt.claim.sub', 'd2000000-0000-4000-8000-00000000000d', true);
insert into public.user_blocks (blocker_id, blocked_id)
values ('d2000000-0000-4000-8000-00000000000d', 'a2000000-0000-4000-8000-00000000000a');
do $$
begin
  if exists (select from public.list_focus_rooms()) then
    raise exception 'a blocked relationship still sees rooms';
  end if;
  if public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'join', gen_random_uuid()) then
    raise exception 'joined across a block';
  end if;
end;
$$;

-- The host leaves; the room stays open while the friend is in it. When the friend leaves, it closes
-- and nobody can join it any more.
select set_config('request.jwt.claim.sub', 'a2000000-0000-4000-8000-00000000000a', true);
select public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'leave', gen_random_uuid());
select set_config('request.jwt.claim.sub', 'b2000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if not exists (select from public.list_focus_rooms() where id = 'f1000000-0000-4000-8000-000000000001' and "isOpen") then
    raise exception 'the room closed when the host left';
  end if;
  perform public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'leave', gen_random_uuid());
  if exists (select from public.list_focus_rooms() where id = 'f1000000-0000-4000-8000-000000000001' and "isOpen") then
    raise exception 'the room stayed open after everyone left';
  end if;
  if public.focus_room_event('f1000000-0000-4000-8000-000000000001', 'join', gen_random_uuid()) then
    raise exception 'joined a room that had ended';
  end if;
end;
$$;

reset role;
set local role anon;
do $$
begin
  begin
    perform public.list_focus_rooms();
    raise exception 'the anonymous role can list rooms';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

reset role;
rollback;
\echo 'focus_rooms: all checks passed'
