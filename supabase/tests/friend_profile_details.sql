-- Friend profile details (migration 0035): only an accepted friend, never across a block; Milo only when allowed;
-- achievements only when shown to friends and not health-derived; goals only when shared with a circle both are in,
-- never a private one in any form.
-- Run on a disposable local database after applying every migration:
--   psql -X -v ON_ERROR_STOP=1 -f supabase/tests/friend_profile_details.sql
begin;

insert into auth.users (id) values
  ('a3500000-0000-4000-8000-00000000000a'), -- viewer
  ('b3500000-0000-4000-8000-00000000000b'), -- accepted friend
  ('c3500000-0000-4000-8000-00000000000c'), -- stranger to the viewer, friend of the friend
  ('d3500000-0000-4000-8000-00000000000d'), -- friend of the viewer who blocked the viewer
  ('e3500000-0000-4000-8000-00000000000e'), -- owns a circle only the friend is in
  ('f3500000-0000-4000-8000-00000000000f'), -- mutual friend
  ('a3500000-0000-4000-8000-0000000000a1'); -- asked the viewer, not accepted yet

insert into public.friendships (requester_id, recipient_id, accepted_at) values
  ('a3500000-0000-4000-8000-00000000000a', 'b3500000-0000-4000-8000-00000000000b', now()),
  ('a3500000-0000-4000-8000-00000000000a', 'd3500000-0000-4000-8000-00000000000d', now()),
  ('a3500000-0000-4000-8000-00000000000a', 'f3500000-0000-4000-8000-00000000000f', now()),
  ('b3500000-0000-4000-8000-00000000000b', 'f3500000-0000-4000-8000-00000000000f', now()),
  ('b3500000-0000-4000-8000-00000000000b', 'c3500000-0000-4000-8000-00000000000c', now()),
  ('b3500000-0000-4000-8000-00000000000b', 'd3500000-0000-4000-8000-00000000000d', now());
insert into public.friendships (requester_id, recipient_id) values
  ('a3500000-0000-4000-8000-0000000000a1', 'a3500000-0000-4000-8000-00000000000a');
insert into public.user_blocks (blocker_id, blocked_id) values
  ('d3500000-0000-4000-8000-00000000000d', 'a3500000-0000-4000-8000-00000000000a');

update public.profiles set banner_url = 'https://example.invalid/banner.jpg', shows_milo_to_others = false,
  milo_appearance = '{"version": 2, "colorID": "peach"}'::jsonb
where id in ('b3500000-0000-4000-8000-00000000000b', 'a3500000-0000-4000-8000-0000000000a1');

-- Circles: C1 has the viewer and the friend, C2 only the friend.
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

-- The friend's goals.
insert into public.goals (id, owner_id, title, category, metric_kind, target_value, cadence, visibility, tracking, tracking_source) values
  ('93500000-0000-4000-8000-000000000001', 'b3500000-0000-4000-8000-00000000000b', 'SECRET private goal', 'reading', 'completion', 1, 'total', 'private', 'manual', null),
  ('93500000-0000-4000-8000-000000000002', 'b3500000-0000-4000-8000-00000000000b', 'Shared with both', 'reading', 'completion', 4, 'total', 'circles', 'manual', null),
  ('93500000-0000-4000-8000-000000000003', 'b3500000-0000-4000-8000-00000000000b', 'Shared elsewhere', 'reading', 'completion', 1, 'total', 'circles', 'manual', null),
  ('93500000-0000-4000-8000-000000000004', 'b3500000-0000-4000-8000-00000000000b', 'From Health', 'fitness', 'completion', 1, 'total', 'circles', 'automatic_when_authorized', 'healthkit.steps');
-- A share row on the private goal too: visibility still wins.
insert into public.goal_circle_shares (goal_id, circle_id) values
  ('93500000-0000-4000-8000-000000000001', 'c3510000-0000-4000-8000-000000000001'),
  ('93500000-0000-4000-8000-000000000002', 'c3510000-0000-4000-8000-000000000001'),
  ('93500000-0000-4000-8000-000000000003', 'c3510000-0000-4000-8000-000000000002'),
  ('93500000-0000-4000-8000-000000000004', 'c3510000-0000-4000-8000-000000000001');
insert into public.progress_entries (goal_id, owner_id, value, source) values
  ('93500000-0000-4000-8000-000000000002', 'b3500000-0000-4000-8000-00000000000b', 1, 'manual'),
  ('93500000-0000-4000-8000-000000000002', 'b3500000-0000-4000-8000-00000000000b', 3, 'health_kit');

-- Achievements: one shown to friends, one private, one health-derived (shown to friends but never on a profile).
insert into public.user_achievements (user_id, achievement_id, unlocked_at, definition_version, visibility, idempotency_key) values
  ('b3500000-0000-4000-8000-00000000000b', 'day-one', now(), 1, 'friends', 'unlock:day-one'),
  ('b3500000-0000-4000-8000-00000000000b', 'first-pod', now(), 1, 'private', 'unlock:first-pod'),
  ('b3500000-0000-4000-8000-00000000000b', 'road-runner', now(), 1, 'friends', 'unlock:road-runner');

-- Challenges: both in X; in Y the friend asked to be shown without a name; Z has ended.
insert into public.group_challenges (id, creator_id, title, kind, measure, target, starts_at, ends_at) values
  ('83500000-0000-4000-8000-000000000001', 'a3500000-0000-4000-8000-00000000000a', 'Both in X', 'collective', '{"unit":"pages"}', 100, now() - interval '1 day', now() + interval '10 days'),
  ('83500000-0000-4000-8000-000000000002', 'a3500000-0000-4000-8000-00000000000a', 'Hidden Y', 'collective', '{"unit":"pages"}', 100, now() - interval '1 day', now() + interval '10 days'),
  ('83500000-0000-4000-8000-000000000003', 'a3500000-0000-4000-8000-00000000000a', 'Ended Z', 'collective', '{"unit":"pages"}', 100, now() - interval '1 day', now() + interval '10 days');
insert into public.challenge_members (challenge_id, user_id) values
  ('83500000-0000-4000-8000-000000000001', 'a3500000-0000-4000-8000-00000000000a'),
  ('83500000-0000-4000-8000-000000000001', 'b3500000-0000-4000-8000-00000000000b'),
  ('83500000-0000-4000-8000-000000000002', 'a3500000-0000-4000-8000-00000000000a'),
  ('83500000-0000-4000-8000-000000000002', 'b3500000-0000-4000-8000-00000000000b'),
  ('83500000-0000-4000-8000-000000000003', 'a3500000-0000-4000-8000-00000000000a'),
  ('83500000-0000-4000-8000-000000000003', 'b3500000-0000-4000-8000-00000000000b');
update public.challenge_members set hides_name = true
where challenge_id = '83500000-0000-4000-8000-000000000002' and user_id = 'b3500000-0000-4000-8000-00000000000b';
update public.group_challenges set ended_at = now() where id = '83500000-0000-4000-8000-000000000003';

set local role authenticated;
select set_config('request.jwt.claim.sub', 'a3500000-0000-4000-8000-00000000000a', true);

-- The accepted friend.
do $$
declare
  d jsonb := public.friend_profile_details('b3500000-0000-4000-8000-00000000000b');
begin
  if d is null then raise exception 'an accepted friend has no details'; end if;
  if (d ->> 'sharedCircleCount')::int <> 1 or d -> 'sharedCircles' -> 0 ->> 'name' <> 'Both of us' then
    raise exception 'shared circles wrong: %', d -> 'sharedCircles';
  end if;
  if position('Not yours' in d::text) > 0 then raise exception 'a circle the viewer is not in was named'; end if;
  if (d ->> 'sharedChallengeCount')::int <> 1 or d -> 'sharedChallenges' -> 0 ->> 'title' <> 'Both in X' then
    raise exception 'shared challenges wrong: %', d -> 'sharedChallenges';
  end if;
  if (d ->> 'mutualFriendCount')::int <> 1
     or d -> 'mutualFriends' -> 0 ->> 'id' <> 'f3500000-0000-4000-8000-00000000000f' then
    raise exception 'mutual friends wrong: %', d -> 'mutualFriends';
  end if;
  if jsonb_array_length(d -> 'achievements') <> 1 or d -> 'achievements' -> 0 ->> 'achievementID' <> 'day-one' then
    raise exception 'achievements wrong: %', d -> 'achievements';
  end if;
  -- Goals: only the one shared with a circle both are in; Health entries don't count.
  if jsonb_array_length(d -> 'sharedGoals') <> 1
     or d -> 'sharedGoals' -> 0 ->> 'id' <> '93500000-0000-4000-8000-000000000002' then
    raise exception 'shared goals wrong: %', d -> 'sharedGoals';
  end if;
  if (d -> 'sharedGoals' -> 0 ->> 'fraction')::numeric <> 0.25 then
    raise exception 'progress counted a Health entry: %', d -> 'sharedGoals' -> 0;
  end if;
  -- A private goal leaves no trace: no title, no id, no count.
  if position('SECRET' in d::text) > 0 or position('93500000-0000-4000-8000-000000000001' in d::text) > 0 then
    raise exception 'a private goal leaked';
  end if;
  if position('Shared elsewhere' in d::text) > 0 then raise exception 'a goal shared with a circle the viewer is not in leaked'; end if;
  if position('From Health' in d::text) > 0 then raise exception 'a Health-fed goal was shown'; end if;
end;
$$;

-- Milo hidden by the friend: neither the look nor anything else.
do $$
declare
  p jsonb;
begin
  select person into p from public.list_friend_connections() where person ->> 'id' = 'b3500000-0000-4000-8000-00000000000b';
  if (p ->> 'showsMilo')::boolean or p -> 'miloAppearance' <> 'null'::jsonb then raise exception 'a hidden Milo was sent: %', p; end if;
  if p ->> 'bannerURL' is null then raise exception 'an accepted friend has no banner photo'; end if;
  -- A pending request carries nothing new.
  select person into p from public.list_friend_connections() where person ->> 'id' = 'a3500000-0000-4000-8000-0000000000a1';
  if p ->> 'bannerURL' is not null or (p ->> 'showsMilo')::boolean or p -> 'miloAppearance' <> 'null'::jsonb then
    raise exception 'a pending request carries banner or Milo: %', p;
  end if;
  if public.friend_profile_details('a3500000-0000-4000-8000-0000000000a1') is not null then
    raise exception 'a pending request has details';
  end if;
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
begin
  if public.friend_profile_details('a3500000-0000-4000-8000-00000000000a') is not null then
    raise exception 'details crossed a block (blocker)';
  end if;
end;
$$;
-- The friend's friend who isn't the viewer's: the friend's details don't name them as mutual for the friend's other
-- friends either way, and they see nothing of the viewer.
select set_config('request.jwt.claim.sub', 'c3500000-0000-4000-8000-00000000000c', true);
do $$
begin
  if public.friend_profile_details('a3500000-0000-4000-8000-00000000000a') is not null then
    raise exception 'a non-friend has details of the viewer';
  end if;
end;
$$;
-- The blocker's mutual-friend view of the friend leaves out the person they blocked.
select set_config('request.jwt.claim.sub', 'd3500000-0000-4000-8000-00000000000d', true);
do $$
declare
  d jsonb := public.friend_profile_details('b3500000-0000-4000-8000-00000000000b');
begin
  if d is null then raise exception 'the blocker has no details of their own friend'; end if;
  if position('a3500000-0000-4000-8000-00000000000a' in d::text) > 0 then
    raise exception 'a blocked person appears in mutual friends';
  end if;
end;
$$;

-- Anonymous callers cannot call it.
reset role;
set local role anon;
do $$
declare
  refused boolean := false;
begin
  begin
    perform public.friend_profile_details('b3500000-0000-4000-8000-00000000000b');
  exception when insufficient_privilege then
    refused := true;
  end;
  if not refused then raise exception 'anon can call friend_profile_details'; end if;
end;
$$;
reset role;

rollback;
