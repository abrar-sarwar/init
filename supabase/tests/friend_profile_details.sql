-- Friend profile details (migration 0035): only an accepted friend, never across a block; Milo only when allowed;
-- pictures only as well-formed paths and a banner only for friends (view and storage); achievements only when shown to
-- friends and not health-derived; goals only when shared with a circle both are in, never a private one in any form;
-- challenges only while both are in them and they are running; mutual friends never across a block on either side.
-- Run on a disposable local database after applying every migration (scripts/db-test.sh):
--   psql -X -v ON_ERROR_STOP=1 -f supabase/tests/friend_profile_details.sql
begin;

insert into auth.users (id) values
  ('a3500000-0000-4000-8000-00000000000a'), -- viewer (V)
  ('b3500000-0000-4000-8000-00000000000b'), -- accepted friend (B)
  ('c3500000-0000-4000-8000-00000000000c'), -- friend of B, stranger to V (C)
  ('d3500000-0000-4000-8000-00000000000d'), -- friend of V and B who then blocks V (D)
  ('e3500000-0000-4000-8000-00000000000e'), -- owns a circle only B is in; not a friend of anyone (E)
  ('f3500000-0000-4000-8000-00000000000f'), -- mutual friend (M)
  ('a3600000-0000-4000-8000-0000000000a1'), -- asked V, not accepted yet (R)
  ('a3700000-0000-4000-8000-0000000000a7'), -- V asked them, not accepted yet (G)
  ('a3800000-0000-4000-8000-0000000000a8'); -- friend of V and of B, but B blocked them (M2)

insert into public.friendships (requester_id, recipient_id, accepted_at) values
  ('a3500000-0000-4000-8000-00000000000a', 'b3500000-0000-4000-8000-00000000000b', now()),
  ('a3500000-0000-4000-8000-00000000000a', 'd3500000-0000-4000-8000-00000000000d', now()),
  ('a3500000-0000-4000-8000-00000000000a', 'f3500000-0000-4000-8000-00000000000f', now()),
  ('a3500000-0000-4000-8000-00000000000a', 'a3800000-0000-4000-8000-0000000000a8', now()),
  ('b3500000-0000-4000-8000-00000000000b', 'f3500000-0000-4000-8000-00000000000f', now()),
  ('b3500000-0000-4000-8000-00000000000b', 'c3500000-0000-4000-8000-00000000000c', now()),
  ('b3500000-0000-4000-8000-00000000000b', 'd3500000-0000-4000-8000-00000000000d', now());
insert into public.friendships (requester_id, recipient_id) values
  ('a3600000-0000-4000-8000-0000000000a1', 'a3500000-0000-4000-8000-00000000000a'),
  ('a3500000-0000-4000-8000-00000000000a', 'a3700000-0000-4000-8000-0000000000a7');
-- D blocks V: the trigger ends their friendship.
insert into public.user_blocks (blocker_id, blocked_id) values
  ('d3500000-0000-4000-8000-00000000000d', 'a3500000-0000-4000-8000-00000000000a');
do $$
begin
  if exists (select 1 from public.friendships where 'd3500000-0000-4000-8000-00000000000d' in (requester_id, recipient_id)
             and 'a3500000-0000-4000-8000-00000000000a' in (requester_id, recipient_id)) then
    raise exception 'a block did not end the friendship';
  end if;
end;
$$;
-- B blocked M2 earlier, and a friendship row between them exists anyway (written after the block, so the trigger did
-- not see it): mutual friends must still leave M2 out.
insert into public.user_blocks (blocker_id, blocked_id) values
  ('b3500000-0000-4000-8000-00000000000b', 'a3800000-0000-4000-8000-0000000000a8');
insert into public.friendships (requester_id, recipient_id, accepted_at) values
  ('b3500000-0000-4000-8000-00000000000b', 'a3800000-0000-4000-8000-0000000000a8', now());

-- Pictures: paths in each person's own folder (0034); B hides Milo for now.
update public.profiles set
  avatar_url = 'b3500000-0000-4000-8000-00000000000b/avatar-abcdefgh.jpg',
  banner_url = 'b3500000-0000-4000-8000-00000000000b/banner-abcdefgh.jpg',
  shows_milo_to_others = false,
  milo_appearance = '{"version": 2, "colorID": "peach"}'::jsonb
where id = 'b3500000-0000-4000-8000-00000000000b';
update public.profiles set
  banner_url = 'a3600000-0000-4000-8000-0000000000a1/banner-abcdefgh.jpg',
  milo_appearance = '{"version": 2, "colorID": "peach"}'::jsonb
where id = 'a3600000-0000-4000-8000-0000000000a1';
update public.profiles set banner_url = 'a3700000-0000-4000-8000-0000000000a7/banner-abcdefgh.jpg'
where id = 'a3700000-0000-4000-8000-0000000000a7';
update public.profiles set avatar_url = 'd3500000-0000-4000-8000-00000000000d/avatar-abcdefgh.jpg'
where id = 'd3500000-0000-4000-8000-00000000000d';
insert into storage.objects (bucket_id, name, owner) values
  ('profile-media', 'b3500000-0000-4000-8000-00000000000b/avatar-abcdefgh.jpg', 'b3500000-0000-4000-8000-00000000000b'),
  ('profile-media', 'b3500000-0000-4000-8000-00000000000b/banner-abcdefgh.jpg', 'b3500000-0000-4000-8000-00000000000b'),
  ('profile-media', 'd3500000-0000-4000-8000-00000000000d/avatar-abcdefgh.jpg', 'd3500000-0000-4000-8000-00000000000d');

-- A raw https banner can't be stored (0034), whoever writes it.
do $$
declare
  refused boolean := false;
begin
  begin
    update public.profiles set banner_url = 'https://attacker.example/banner.jpg' where id = 'b3500000-0000-4000-8000-00000000000b';
  exception when check_violation then
    refused := true;
  end;
  if not refused then raise exception 'a raw https banner was stored'; end if;
end;
$$;

-- Circles: C1 has V and B, C2 only B.
insert into public.circles (id, owner_id, name, visibility) values
  ('c3510000-0000-4000-8000-000000000001', 'b3500000-0000-4000-8000-00000000000b', 'Both of us', 'private'),
  ('c3510000-0000-4000-8000-000000000002', 'e3500000-0000-4000-8000-00000000000e', 'Not yours', 'private');
select set_config('request.jwt.claim.sub', 'b3500000-0000-4000-8000-00000000000b', true);
insert into public.circle_members (circle_id, user_id) values
  ('c3510000-0000-4000-8000-000000000001', 'a3500000-0000-4000-8000-00000000000a'),
  ('c3510000-0000-4000-8000-000000000001', 'b3500000-0000-4000-8000-00000000000b')
  on conflict do nothing;
select set_config('request.jwt.claim.sub', 'e3500000-0000-4000-8000-00000000000e', true);
insert into public.circle_members (circle_id, user_id) values
  ('c3510000-0000-4000-8000-000000000002', 'b3500000-0000-4000-8000-00000000000b'),
  ('c3510000-0000-4000-8000-000000000002', 'e3500000-0000-4000-8000-00000000000e')
  on conflict do nothing;

-- B's goals.
insert into public.goals (id, owner_id, title, category, metric_kind, metric_unit_label, target_value, cadence, visibility, tracking, tracking_source, is_archived) values
  ('93500000-0000-4000-8000-000000000001', 'b3500000-0000-4000-8000-00000000000b', 'SECRET private goal', 'reading', 'completion', null, 1, 'total', 'private', 'manual', null, false),
  ('93500000-0000-4000-8000-000000000002', 'b3500000-0000-4000-8000-00000000000b', 'Shared with both', 'reading', 'count', 'pages', 4, 'total', 'circles', 'manual', null, false),
  ('93500000-0000-4000-8000-000000000003', 'b3500000-0000-4000-8000-00000000000b', 'Shared elsewhere', 'reading', 'completion', null, 1, 'total', 'circles', 'manual', null, false),
  ('93500000-0000-4000-8000-000000000004', 'b3500000-0000-4000-8000-00000000000b', 'From Health', 'fitness', 'completion', null, 1, 'total', 'circles', 'automatic_when_authorized', 'healthkit.steps', false),
  ('93500000-0000-4000-8000-000000000005', 'b3500000-0000-4000-8000-00000000000b', 'ARCHIVED goal', 'reading', 'completion', null, 1, 'total', 'circles', 'manual', null, true),
  ('93500000-0000-4000-8000-000000000006', 'b3500000-0000-4000-8000-00000000000b', 'PUBLIC unshared goal', 'reading', 'completion', null, 1, 'total', 'public', 'manual', null, false),
  ('93500000-0000-4000-8000-000000000007', 'b3500000-0000-4000-8000-00000000000b', 'Weekly done', 'reading', 'count', 'pages', 3, 'weekly', 'circles', 'manual', null, false);
-- A share row on the private goal too: visibility still wins.
insert into public.goal_circle_shares (goal_id, circle_id) values
  ('93500000-0000-4000-8000-000000000001', 'c3510000-0000-4000-8000-000000000001'),
  ('93500000-0000-4000-8000-000000000002', 'c3510000-0000-4000-8000-000000000001'),
  ('93500000-0000-4000-8000-000000000003', 'c3510000-0000-4000-8000-000000000002'),
  ('93500000-0000-4000-8000-000000000004', 'c3510000-0000-4000-8000-000000000001'),
  ('93500000-0000-4000-8000-000000000005', 'c3510000-0000-4000-8000-000000000001'),
  ('93500000-0000-4000-8000-000000000007', 'c3510000-0000-4000-8000-000000000001');
insert into public.progress_entries (goal_id, owner_id, value, source) values
  ('93500000-0000-4000-8000-000000000002', 'b3500000-0000-4000-8000-00000000000b', 1, 'manual'),
  ('93500000-0000-4000-8000-000000000002', 'b3500000-0000-4000-8000-00000000000b', 3, 'health_kit');
-- The owner's device recorded this week (Monday start) as done for the weekly goal, with no entries on the server.
insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at) values
  ('93500000-0000-4000-8000-000000000007', 'b3500000-0000-4000-8000-00000000000b',
   'w:' || to_char(date_trunc('week', (now() at time zone 'UTC')::date)::date, 'YYYY-MM-DD'), now());

-- Achievements: one shown to friends, one private, one health-derived (shown to friends but never on a profile).
insert into public.user_achievements (user_id, achievement_id, unlocked_at, definition_version, visibility, idempotency_key) values
  ('b3500000-0000-4000-8000-00000000000b', 'day-one', now(), 1, 'friends', 'unlock:day-one'),
  ('b3500000-0000-4000-8000-00000000000b', 'first-pod', now(), 1, 'private', 'unlock:first-pod'),
  ('b3500000-0000-4000-8000-00000000000b', 'road-runner', now(), 1, 'friends', 'unlock:road-runner');

-- Challenges: both in X; in Y B hides their name; Z has ended; W B has left; P B was removed; Q is past its end.
insert into public.group_challenges (id, creator_id, title, kind, measure, target, starts_at, ends_at) values
  ('83500000-0000-4000-8000-000000000001', 'a3500000-0000-4000-8000-00000000000a', 'Both in X', 'collective', '{"unit":"pages"}', 100, now() - interval '1 day', now() + interval '10 days'),
  ('83500000-0000-4000-8000-000000000002', 'a3500000-0000-4000-8000-00000000000a', 'Hidden Y', 'collective', '{"unit":"pages"}', 100, now() - interval '1 day', now() + interval '10 days'),
  ('83500000-0000-4000-8000-000000000003', 'a3500000-0000-4000-8000-00000000000a', 'Ended Z', 'collective', '{"unit":"pages"}', 100, now() - interval '1 day', now() + interval '10 days'),
  ('83500000-0000-4000-8000-000000000004', 'a3500000-0000-4000-8000-00000000000a', 'Left W', 'collective', '{"unit":"pages"}', 100, now() - interval '1 day', now() + interval '10 days'),
  ('83500000-0000-4000-8000-000000000005', 'a3500000-0000-4000-8000-00000000000a', 'Removed P', 'collective', '{"unit":"pages"}', 100, now() - interval '1 day', now() + interval '10 days'),
  ('83500000-0000-4000-8000-000000000006', 'a3500000-0000-4000-8000-00000000000a', 'Past Q', 'collective', '{"unit":"pages"}', 100, now() - interval '20 days', now() - interval '1 day');
insert into public.challenge_members (challenge_id, user_id)
select c, u from unnest(array[
  '83500000-0000-4000-8000-000000000001', '83500000-0000-4000-8000-000000000002', '83500000-0000-4000-8000-000000000003',
  '83500000-0000-4000-8000-000000000004', '83500000-0000-4000-8000-000000000005', '83500000-0000-4000-8000-000000000006']::uuid[]) c
cross join unnest(array['a3500000-0000-4000-8000-00000000000a', 'b3500000-0000-4000-8000-00000000000b']::uuid[]) u;
update public.challenge_members set hides_name = true
where challenge_id = '83500000-0000-4000-8000-000000000002' and user_id = 'b3500000-0000-4000-8000-00000000000b';
update public.challenge_members set state = 'left', left_at = now()
where challenge_id = '83500000-0000-4000-8000-000000000004' and user_id = 'b3500000-0000-4000-8000-00000000000b';
update public.challenge_members set state = 'removed', left_at = now()
where challenge_id = '83500000-0000-4000-8000-000000000005' and user_id = 'b3500000-0000-4000-8000-00000000000b';
update public.group_challenges set ended_at = now() where id = '83500000-0000-4000-8000-000000000003';

set local role authenticated;
select set_config('request.jwt.claim.sub', 'a3500000-0000-4000-8000-00000000000a', true);

-- The accepted friend.
do $$
declare
  d jsonb := public.friend_profile_details('b3500000-0000-4000-8000-00000000000b');
  goals jsonb;
begin
  if d is null then raise exception 'an accepted friend has no details'; end if;
  if (d ->> 'sharedCircleCount')::int <> 1 or d -> 'sharedCircles' -> 0 ->> 'name' <> 'Both of us' then
    raise exception 'shared circles wrong: %', d -> 'sharedCircles';
  end if;
  if position('Not yours' in d::text) > 0 then raise exception 'a circle the viewer is not in was named'; end if;
  if (d ->> 'sharedChallengeCount')::int <> 1 or d -> 'sharedChallenges' -> 0 ->> 'title' <> 'Both in X' then
    raise exception 'shared challenges wrong (hidden name, ended, left, removed or past): %', d -> 'sharedChallenges';
  end if;
  if (d ->> 'mutualFriendCount')::int <> 1
     or d -> 'mutualFriends' -> 0 ->> 'id' <> 'f3500000-0000-4000-8000-00000000000f' then
    raise exception 'mutual friends wrong (C is not the viewer''s friend, M2 is blocked by B): %', d -> 'mutualFriends';
  end if;
  if jsonb_array_length(d -> 'achievements') <> 1 or d -> 'achievements' -> 0 ->> 'achievementID' <> 'day-one' then
    raise exception 'achievements wrong: %', d -> 'achievements';
  end if;
  -- Goals: only the ones shared with a circle both are in; Health entries don't count; a recorded period is done.
  select jsonb_object_agg(g ->> 'title', g) into goals from jsonb_array_elements(d -> 'sharedGoals') g;
  if jsonb_array_length(d -> 'sharedGoals') <> 2 or goals -> 'Shared with both' is null or goals -> 'Weekly done' is null then
    raise exception 'shared goals wrong: %', d -> 'sharedGoals';
  end if;
  if (goals -> 'Shared with both' ->> 'fraction')::numeric <> 0.25 then
    raise exception 'progress counted a Health entry: %', goals -> 'Shared with both';
  end if;
  if not (goals -> 'Weekly done' ->> 'isComplete')::boolean or (goals -> 'Weekly done' ->> 'fraction')::numeric <> 1 then
    raise exception 'a recorded completion was not shown as done: %', goals -> 'Weekly done';
  end if;
  -- Private, archived, unshared public and elsewhere-shared goals leave no trace.
  if position('SECRET' in d::text) > 0 or position('93500000-0000-4000-8000-000000000001' in d::text) > 0 then
    raise exception 'a private goal leaked';
  end if;
  if position('ARCHIVED' in d::text) > 0 then raise exception 'an archived goal leaked'; end if;
  if position('PUBLIC unshared' in d::text) > 0 then raise exception 'a public goal with no share was shown'; end if;
  if position('Shared elsewhere' in d::text) > 0 then raise exception 'a goal shared with a circle the viewer is not in leaked'; end if;
  if position('From Health' in d::text) > 0 then raise exception 'a Health-fed goal was shown'; end if;
end;
$$;

-- Connections: Milo hidden by B; pictures as paths; requests either way carry nothing new.
do $$
declare
  p jsonb;
begin
  select person into p from public.list_friend_connections() where person ->> 'id' = 'b3500000-0000-4000-8000-00000000000b';
  if (p ->> 'showsMilo')::boolean or p -> 'miloAppearance' <> 'null'::jsonb then raise exception 'a hidden Milo was sent: %', p; end if;
  if p ->> 'bannerURL' <> 'b3500000-0000-4000-8000-00000000000b/banner-abcdefgh.jpg'
     or p ->> 'avatarURL' <> 'b3500000-0000-4000-8000-00000000000b/avatar-abcdefgh.jpg' then
    raise exception 'an accepted friend''s pictures are not their paths: %', p;
  end if;
  select person into p from public.list_friend_connections() where person ->> 'id' = 'a3600000-0000-4000-8000-0000000000a1';
  if p is null or p ->> 'bannerURL' is not null or (p ->> 'showsMilo')::boolean or p -> 'miloAppearance' <> 'null'::jsonb then
    raise exception 'an incoming request carries banner or Milo: %', p;
  end if;
  select person into p from public.list_friend_connections() where person ->> 'id' = 'a3700000-0000-4000-8000-0000000000a7';
  if p is null or p ->> 'bannerURL' is not null or (p ->> 'showsMilo')::boolean then
    raise exception 'an outgoing request carries banner or Milo: %', p;
  end if;
  if public.friend_profile_details('a3600000-0000-4000-8000-0000000000a1') is not null
     or public.friend_profile_details('a3700000-0000-4000-8000-0000000000a7') is not null then
    raise exception 'a pending request has details';
  end if;
end;
$$;

-- The banner is for friends only, through the view and through storage. Avatars stay readable unless blocked.
do $$
begin
  if (select banner_url from public.public_profiles where id = 'b3500000-0000-4000-8000-00000000000b') is null then
    raise exception 'a friend cannot see the banner through public_profiles';
  end if;
  if (select banner_url from public.public_profiles where id = 'a3700000-0000-4000-8000-0000000000a7') is not null then
    raise exception 'a pending request exposes the banner through public_profiles';
  end if;
  if (select count(*) from storage.objects where name = 'b3500000-0000-4000-8000-00000000000b/banner-abcdefgh.jpg') <> 1 then
    raise exception 'a friend cannot read the banner object';
  end if;
  if (select count(*) from storage.objects where name = 'd3500000-0000-4000-8000-00000000000d/avatar-abcdefgh.jpg') <> 0 then
    raise exception 'an avatar was readable across a block';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'e3500000-0000-4000-8000-00000000000e', true);
do $$
begin
  if (select banner_url from public.public_profiles where id = 'b3500000-0000-4000-8000-00000000000b') is not null then
    raise exception 'a non-friend can see the banner through public_profiles';
  end if;
  if (select count(*) from storage.objects where name = 'b3500000-0000-4000-8000-00000000000b/banner-abcdefgh.jpg') <> 0 then
    raise exception 'a non-friend can read the banner object';
  end if;
  if (select count(*) from storage.objects where name = 'b3500000-0000-4000-8000-00000000000b/avatar-abcdefgh.jpg') <> 1 then
    raise exception 'a signed-in non-friend cannot read a current avatar';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'b3500000-0000-4000-8000-00000000000b', true);
do $$
begin
  if (select banner_url from public.public_profiles where id = 'b3500000-0000-4000-8000-00000000000b') is null then
    raise exception 'the owner cannot see their own banner through public_profiles';
  end if;
end;
$$;

-- A raw https value that got past the table check (defence in depth) is never returned.
reset role;
alter table public.profiles drop constraint profiles_banner_path_own;
update public.profiles set banner_url = 'https://attacker.example/banner.jpg' where id = 'b3500000-0000-4000-8000-00000000000b';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a3500000-0000-4000-8000-00000000000a', true);
do $$
declare
  p jsonb;
begin
  select person into p from public.list_friend_connections() where person ->> 'id' = 'b3500000-0000-4000-8000-00000000000b';
  if p ->> 'bannerURL' is not null then raise exception 'a raw https banner was returned: %', p; end if;
end;
$$;

-- Milo shown once allowed.
reset role;
update public.profiles set shows_milo_to_others = true where id = 'b3500000-0000-4000-8000-00000000000b';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a3500000-0000-4000-8000-00000000000a', true);
do $$
declare
  p jsonb;
begin
  select person into p from public.list_friend_connections() where person ->> 'id' = 'b3500000-0000-4000-8000-00000000000b';
  if not (p ->> 'showsMilo')::boolean or p -> 'miloAppearance' ->> 'colorID' <> 'peach' then
    raise exception 'an allowed Milo was not sent: %', p;
  end if;
end;
$$;

-- Strangers and blocks get nothing, either way round.
do $$
begin
  if public.friend_profile_details('c3500000-0000-4000-8000-00000000000c') is not null then
    raise exception 'a stranger has details';
  end if;
  if public.friend_profile_details('d3500000-0000-4000-8000-00000000000d') is not null then
    raise exception 'details crossed a block (blocked viewer)';
  end if;
  if public.friend_profile_details('a3500000-0000-4000-8000-00000000000a') is not null then
    raise exception 'the viewer has details of themselves';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'd3500000-0000-4000-8000-00000000000d', true);
do $$
declare
  d jsonb;
begin
  if public.friend_profile_details('a3500000-0000-4000-8000-00000000000a') is not null then
    raise exception 'details crossed a block (blocker)';
  end if;
  -- The blocker's view of a shared friend never names the person they blocked as mutual.
  d := public.friend_profile_details('b3500000-0000-4000-8000-00000000000b');
  if d is null then raise exception 'the blocker has no details of their own friend'; end if;
  if position('a3500000-0000-4000-8000-00000000000a' in d::text) > 0 then
    raise exception 'a blocked person appears in mutual friends';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'c3500000-0000-4000-8000-00000000000c', true);
do $$
begin
  if public.friend_profile_details('a3500000-0000-4000-8000-00000000000a') is not null then
    raise exception 'a non-friend has details of the viewer';
  end if;
end;
$$;

-- Anonymous callers cannot call either function.
reset role;
set local role anon;
do $$
declare
  refused integer := 0;
begin
  begin
    perform public.friend_profile_details('b3500000-0000-4000-8000-00000000000b');
  exception when insufficient_privilege then
    refused := refused + 1;
  end;
  begin
    perform public.list_friend_connections();
  exception when insufficient_privilege then
    refused := refused + 1;
  end;
  if refused <> 2 then raise exception 'anon can call friend_profile_details or list_friend_connections'; end if;
end;
$$;
reset role;

select 'friend_profile_details: all checks passed' as result;
rollback;
