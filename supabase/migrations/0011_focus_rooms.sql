-- 0011_focus_rooms.sql
-- Shared focus ("Lock In"): InItCore.FocusRoom, FocusRoomEvent, FocusRoomRules.
-- Additive; not applied to any hosted database.
--
-- * Every event is stamped with the server's now(). A client never supplies a time that counts.
-- * Events are written only through focus_room_event(), which checks who may join and ignores an
--   event id it has already stored, so retries, reconnects and duplicate deliveries add nothing.
-- * Who may join follows FocusRoomRules.canJoin: the host; accepted friends of the host for
--   'friends' rooms; members of the room's circle for 'circle' rooms; invited people for
--   'invited' rooms; never anyone blocked with the host, in either direction.
-- * A participant's goal stays on their device. Only an optional note they chose to share is stored.
-- * Each person's credit is computed from these events (by the app, with the same rules); nothing
--   here stores a total that could be forged.

create table public.focus_rooms (
  id uuid primary key,
  host_id uuid not null references public.profiles (id) on delete cascade,
  title text not null check (char_length(title) between 1 and 60),
  access text not null check (access in ('solo', 'friends', 'circle', 'invited')),
  circle_id uuid references public.circles (id) on delete cascade,
  starts_at timestamptz not null,
  planned_seconds integer check (planned_seconds between 60 and 14400),
  pomodoro jsonb check (pomodoro is null or (jsonb_typeof(pomodoro) = 'object' and octet_length(pomodoro::text) <= 256)),
  recurrence text not null default 'none' check (recurrence in ('none', 'daily', 'weekdays', 'weekly')),
  created_at timestamptz not null default now(),
  constraint focus_rooms_circle_access check ((access = 'circle') = (circle_id is not null))
);

create table public.focus_room_invites (
  room_id uuid not null references public.focus_rooms (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  primary key (room_id, user_id)
);

create table public.focus_room_events (
  id uuid primary key,
  room_id uuid not null references public.focus_rooms (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null check (kind in ('join', 'pause', 'resume', 'leave')),
  -- The server's clock at the moment the event was stored (not the transaction's start), and the
  -- order events were stored in, so two events in the same instant still have an order.
  at timestamptz not null default clock_timestamp(),
  seq bigint generated always as identity
);
create index focus_room_events_room_idx on public.focus_room_events (room_id, at, seq);

create table public.focus_room_notes (
  room_id uuid not null references public.focus_rooms (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  shared_note text check (shared_note is null or char_length(shared_note) between 1 and 80),
  primary key (room_id, user_id)
);

alter table public.focus_rooms enable row level security;
alter table public.focus_room_invites enable row level security;
alter table public.focus_room_events enable row level security;
alter table public.focus_room_notes enable row level security;

revoke all on table public.focus_rooms from public, anon, authenticated;
revoke all on table public.focus_room_invites from public, anon, authenticated;
revoke all on table public.focus_room_events from public, anon, authenticated;
revoke all on table public.focus_room_notes from public, anon, authenticated;
-- Direct reads are limited to the caller's own rows. Everything shared goes through the functions below.
grant select on table public.focus_rooms to authenticated;
grant select on table public.focus_room_invites to authenticated;
grant select on table public.focus_room_events to authenticated;
grant select on table public.focus_room_notes to authenticated;

create policy "focus rooms: hosts read own rooms"
  on public.focus_rooms for select to authenticated using (host_id = (select auth.uid()));
create policy "focus room invites: the invited person reads own invites"
  on public.focus_room_invites for select to authenticated using (user_id = (select auth.uid()));
create policy "focus room events: people read their own events"
  on public.focus_room_events for select to authenticated using (user_id = (select auth.uid()));
create policy "focus room notes: people read their own notes"
  on public.focus_room_notes for select to authenticated using (user_id = (select auth.uid()));

-- Helpers ----------------------------------------------------------------------------------------
-- Not callable by API roles. They answer questions only about the calling user.

create function init_authorization.may_join_focus_room(target uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.focus_rooms r
    where r.id = target and (
      r.host_id = (select auth.uid())
      or (
        not init_authorization.is_blocked_with(r.host_id)
        and case r.access
          when 'friends' then exists (
            select 1 from public.friendships f
            where f.accepted_at is not null
              and ((f.requester_id = r.host_id and f.recipient_id = (select auth.uid()))
                or (f.recipient_id = r.host_id and f.requester_id = (select auth.uid())))
          )
          when 'circle' then public.is_circle_member(r.circle_id)
          when 'invited' then exists (
            select 1 from public.focus_room_invites i where i.room_id = r.id and i.user_id = (select auth.uid())
          )
          else false
        end
      )
    )
  );
$$;
revoke execute on function init_authorization.may_join_focus_room(uuid) from public, anon, authenticated;
grant execute on function init_authorization.may_join_focus_room(uuid) to authenticated;

-- Whether `person` is in the room now: their latest join or leave is a join.
create function init_authorization.is_in_focus_room(target uuid, person uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((
    select e.kind = 'join' from public.focus_room_events e
    where e.room_id = target and e.user_id = person and e.kind in ('join', 'leave')
    order by e.at desc, e.seq desc limit 1
  ), false);
$$;
revoke execute on function init_authorization.is_in_focus_room(uuid, uuid) from public, anon, authenticated;
grant execute on function init_authorization.is_in_focus_room(uuid, uuid) to authenticated;

-- Whether the room is still running: not past its planned end, and, once anyone has joined,
-- somebody still in it.
create function init_authorization.focus_room_is_open(target uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.focus_rooms r
    where r.id = target
      and (r.planned_seconds is null or r.starts_at + make_interval(secs => r.planned_seconds) > now())
      and (
        not exists (select 1 from public.focus_room_events e where e.room_id = r.id)
        or exists (
          select 1 from (select distinct e.user_id from public.focus_room_events e where e.room_id = r.id) p
          where init_authorization.is_in_focus_room(r.id, p.user_id)
        )
      )
  );
$$;
revoke execute on function init_authorization.focus_room_is_open(uuid) from public, anon, authenticated;
grant execute on function init_authorization.focus_room_is_open(uuid) to authenticated;

-- API ---------------------------------------------------------------------------------------------

-- Opens a room as its host. A room for now starts at the server's now(), with the host in it.
create function public.open_focus_room(
  room_id uuid,
  room_title text,
  room_access text,
  room_circle uuid,
  invitees uuid[],
  starts_in_seconds integer,
  planned integer,
  note text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  opens timestamptz := now() + make_interval(secs => greatest(coalesce(starts_in_seconds, 0), 0));
begin
  if me is null then
    return false;
  end if;
  if room_access = 'circle' and not public.is_circle_member(room_circle) then
    return false;
  end if;
  insert into public.focus_rooms (id, host_id, title, access, circle_id, starts_at, planned_seconds)
  values (room_id, me, room_title, room_access, case when room_access = 'circle' then room_circle end, opens, planned)
  on conflict (id) do nothing;
  if not found then
    -- The same room sent again: fine if it is ours, refused otherwise.
    return exists (select 1 from public.focus_rooms r where r.id = room_id and r.host_id = me);
  end if;
  if room_access = 'invited' then
    -- Only people who could see the host at all; a blocked person is never invited.
    insert into public.focus_room_invites (room_id, user_id)
    select room_id, p.id from public.public_profiles p
    where p.id = any (coalesce(invitees, '{}')) and p.id <> me
    on conflict do nothing;
  end if;
  insert into public.focus_room_notes (room_id, user_id, shared_note)
  values (room_id, me, nullif(btrim(left(note, 80)), ''));
  if opens <= now() then
    insert into public.focus_room_events (id, room_id, user_id, kind) values (gen_random_uuid(), room_id, me, 'join');
  end if;
  return true;
end;
$$;

-- Join, pause, resume or leave. The time is the server's. An event id seen before changes nothing.
create function public.focus_room_event(target uuid, event_kind text, event_id uuid, note text default null)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  room public.focus_rooms;
begin
  if me is null or event_kind not in ('join', 'pause', 'resume', 'leave') then
    return false;
  end if;
  if exists (select 1 from public.focus_room_events e where e.id = event_id) then
    return exists (select 1 from public.focus_room_events e where e.id = event_id and e.user_id = me);
  end if;
  select * into room from public.focus_rooms r where r.id = target;
  if not found or not init_authorization.may_join_focus_room(target) then
    return false;
  end if;
  if event_kind = 'join' then
    if room.starts_at > now() or not init_authorization.focus_room_is_open(target) then
      return false;
    end if;
    if init_authorization.is_in_focus_room(target, me) then
      return true;
    end if;
    if (select count(distinct e.user_id) from public.focus_room_events e
        where e.room_id = target and init_authorization.is_in_focus_room(target, e.user_id)) >= 24 then
      return false;
    end if;
    insert into public.focus_room_notes (room_id, user_id, shared_note)
    values (target, me, nullif(btrim(left(note, 80)), ''))
    on conflict (room_id, user_id) do update set shared_note = excluded.shared_note;
  elsif not init_authorization.is_in_focus_room(target, me) then
    return false;
  end if;
  insert into public.focus_room_events (id, room_id, user_id, kind) values (event_id, target, me, event_kind)
  on conflict (id) do nothing;
  return true;
end;
$$;

-- Rooms the caller can see: their own, rooms they are or were in, and open rooms they may join.
create function public.list_focus_rooms()
returns table (id uuid, "hostID" uuid, title text, access text, "circleID" uuid, "startsAt" timestamptz,
  "plannedSeconds" integer, "createdAt" timestamptz, "isOpen" boolean)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.host_id, r.title, r.access, r.circle_id, r.starts_at, r.planned_seconds, r.created_at,
    init_authorization.focus_room_is_open(r.id)
  from public.focus_rooms r
  where r.host_id = (select auth.uid())
     or exists (select 1 from public.focus_room_events e where e.room_id = r.id and e.user_id = (select auth.uid()))
     or (init_authorization.may_join_focus_room(r.id) and init_authorization.focus_room_is_open(r.id)
         and r.starts_at > now() - interval '12 hours')
  order by r.starts_at desc
  limit 50;
$$;

-- A room's events, for anyone in it or allowed to join it.
create function public.list_focus_room_events(target uuid)
returns table (id uuid, "roomID" uuid, "userID" uuid, kind text, at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select e.id, e.room_id, e.user_id, e.kind, e.at
  from public.focus_room_events e
  where e.room_id = target
    and (init_authorization.may_join_focus_room(target)
      or exists (select 1 from public.focus_room_events mine where mine.room_id = target and mine.user_id = (select auth.uid())))
    and not init_authorization.is_blocked_with(e.user_id)
  order by e.at, e.seq;
$$;

-- What people in the room chose to share. Only for people who are, or were, in it.
create function public.list_focus_room_notes(target uuid)
returns table ("userID" uuid, "sharedNote" text)
language sql stable security definer set search_path = ''
as $$
  select n.user_id, n.shared_note
  from public.focus_room_notes n
  where n.room_id = target
    and exists (select 1 from public.focus_room_events mine where mine.room_id = target and mine.user_id = (select auth.uid()))
    and not init_authorization.is_blocked_with(n.user_id);
$$;

revoke execute on function public.open_focus_room(uuid, text, text, uuid, uuid[], integer, integer, text) from public, anon, authenticated;
revoke execute on function public.focus_room_event(uuid, text, uuid, text) from public, anon, authenticated;
revoke execute on function public.list_focus_rooms() from public, anon, authenticated;
revoke execute on function public.list_focus_room_events(uuid) from public, anon, authenticated;
revoke execute on function public.list_focus_room_notes(uuid) from public, anon, authenticated;
grant execute on function public.open_focus_room(uuid, text, text, uuid, uuid[], integer, integer, text) to authenticated;
grant execute on function public.focus_room_event(uuid, text, uuid, text) to authenticated;
grant execute on function public.list_focus_rooms() to authenticated;
grant execute on function public.list_focus_room_events(uuid) to authenticated;
grant execute on function public.list_focus_room_notes(uuid) to authenticated;
