-- Achievements (migration 0017): idempotent unlocks, server-checked social unlocks, health that the
-- server never learns, visibility by friendship / circle / block, and cascade on account deletion.
-- Run on a disposable local database after applying every migration:
--   psql -X -v ON_ERROR_STOP=1 -f supabase/tests/achievements.sql
begin;

insert into auth.users (id) values
  ('a7000000-0000-4000-8000-00000000000a'), -- me
  ('b7000000-0000-4000-8000-00000000000b'), -- accepted friend
  ('c7000000-0000-4000-8000-00000000000c'), -- stranger
  ('d7000000-0000-4000-8000-00000000000d'), -- friend whom I blocked
  ('e7000000-0000-4000-8000-00000000000e'); -- shares a circle with me, not a friend

insert into public.friendships (requester_id, recipient_id, accepted_at) values
  ('a7000000-0000-4000-8000-00000000000a', 'b7000000-0000-4000-8000-00000000000b', now()),
  ('a7000000-0000-4000-8000-00000000000a', 'd7000000-0000-4000-8000-00000000000d', now());
insert into public.user_blocks (blocker_id, blocked_id) values
  ('a7000000-0000-4000-8000-00000000000a', 'd7000000-0000-4000-8000-00000000000d');

insert into public.circles (id, owner_id, name, visibility) values
  ('f7000000-0000-4000-8000-000000000001', 'a7000000-0000-4000-8000-00000000000a', 'Mornings', 'private'),
  ('f7000000-0000-4000-8000-000000000002', 'c7000000-0000-4000-8000-00000000000c', 'Not mine', 'private');
select set_config('request.jwt.claim.sub', 'a7000000-0000-4000-8000-00000000000a', true);
insert into public.circle_members (circle_id, user_id) values
  ('f7000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-00000000000e');

-- A collective challenge I contributed to and that reached its target; one that did not.
-- 0028: created ten days ago, because pod-power and challenge-finisher now need two contributors with contributions on
-- three distinct days that began 24 hours or more after creation (the weaker rule this test used to encode is gone).
insert into public.group_challenges (id, creator_id, title, kind, measure, target, starts_at, ends_at, created_at) values
  ('c7a00000-0000-4000-8000-000000000001', 'a7000000-0000-4000-8000-00000000000a', 'Done together', 'collective',
   '{"duration":{}}'::jsonb, 100, now() - interval '10 days', now() + interval '11 days', now() - interval '10 days'),
  ('c7a00000-0000-4000-8000-000000000002', 'a7000000-0000-4000-8000-00000000000a', 'Not yet', 'collective',
   '{"duration":{}}'::jsonb, 1000, now() - interval '10 days', now() + interval '11 days', now() - interval '10 days');
insert into public.challenge_members (challenge_id, user_id) values
  ('c7a00000-0000-4000-8000-000000000001', 'a7000000-0000-4000-8000-00000000000a'),
  ('c7a00000-0000-4000-8000-000000000002', 'a7000000-0000-4000-8000-00000000000a'),
  ('c7a00000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-00000000000e');
insert into public.challenge_contributions (challenge_id, user_id, entry_id, amount, recorded_at)
select c.id, c.u, gen_random_uuid(), c.amount, now() - make_interval(days => d)
from (values
  ('c7a00000-0000-4000-8000-000000000001'::uuid, 'e7000000-0000-4000-8000-00000000000e'::uuid, 10::numeric),
  ('c7a00000-0000-4000-8000-000000000001'::uuid, 'a7000000-0000-4000-8000-00000000000a'::uuid, 40::numeric),
  ('c7a00000-0000-4000-8000-000000000002'::uuid, 'a7000000-0000-4000-8000-00000000000a'::uuid, 5::numeric)
) as c (id, u, amount)
cross join generate_series(3, 5) as d;

set local role authenticated;

-- The catalog is readable by a signed-in user, and every definition is sane.
select set_config('request.jwt.claim.sub', 'a7000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if (select count(*) from public.achievement_definitions) < 30 then
    raise exception 'the catalog is not seeded';
  end if;
  if exists (select 1 from public.achievement_definitions where health_derived and (server_eligible or default_sharing <> 'private')) then
    raise exception 'a health achievement is not private and local';
  end if;
end;
$$;

-- Unlocks: client-evaluated ones are accepted and idempotent; the earliest time wins; wrong keys are refused.
do $$
declare
  result text;
begin
  result := public.submit_achievement_unlock('seven-days', 'unlock:seven-days', now() - interval '2 days', 'friends', 1);
  if result <> 'accepted' then raise exception 'seven-days: expected accepted, got %', result; end if;
  result := public.submit_achievement_unlock('seven-days', 'unlock:seven-days', now() - interval '1 day', 'friends', 1);
  if result <> 'already' then raise exception 'sending it again should be already, got %', result; end if;
  if (select count(*) from public.user_achievements where user_id = 'a7000000-0000-4000-8000-00000000000a' and achievement_id = 'seven-days') <> 1 then
    raise exception 'the same unlock was stored twice';
  end if;
  -- A later report does not move the time later; an earlier one moves it earlier.
  if (select unlocked_at from public.user_achievements where achievement_id = 'seven-days' and user_id = 'a7000000-0000-4000-8000-00000000000a')
     > now() - interval '47 hours' then
    raise exception 'a later report moved the unlock later';
  end if;
  perform public.submit_achievement_unlock('seven-days', 'unlock:seven-days', now() - interval '5 days', 'friends', 1);
  if (select unlocked_at from public.user_achievements where achievement_id = 'seven-days' and user_id = 'a7000000-0000-4000-8000-00000000000a')
     > now() - interval '119 hours' then
    raise exception 'the earliest time did not win';
  end if;
  if public.submit_achievement_unlock('seven-days', 'unlock:something-else', now(), 'friends', 1) <> 'rejected' then
    raise exception 'a mismatched idempotency key was accepted';
  end if;
  if public.submit_achievement_unlock('no-such-achievement', 'unlock:no-such-achievement', now(), 'friends', 1) <> 'rejected' then
    raise exception 'an unknown achievement was accepted';
  end if;
  if public.submit_achievement_unlock('seven-days', 'unlock:seven-days', now(), 'everyone', 1) <> 'rejected' then
    raise exception 'an unknown visibility was accepted';
  end if;
  -- A future time is clamped to now.
  perform public.submit_achievement_unlock('first-goal', 'unlock:first-goal', now() + interval '30 days', 'private', 1);
  if (select unlocked_at from public.user_achievements where achievement_id = 'first-goal' and user_id = 'a7000000-0000-4000-8000-00000000000a') > now() then
    raise exception 'a future unlock time was stored';
  end if;
end;
$$;

-- Server-eligible unlocks are checked against real data, not trusted.
do $$
begin
  if public.submit_achievement_unlock('first-pod', 'unlock:first-pod', now(), 'friends', 1) <> 'accepted' then
    raise exception 'I own a circle: first-pod should be accepted';
  end if;
  if not (select verified from public.user_achievements where achievement_id = 'first-pod' and user_id = 'a7000000-0000-4000-8000-00000000000a') then
    raise exception 'a checked unlock is not marked verified';
  end if;
  if (select verified from public.user_achievements where achievement_id = 'seven-days' and user_id = 'a7000000-0000-4000-8000-00000000000a') then
    raise exception 'a device-evaluated unlock is marked verified';
  end if;
  if public.submit_achievement_unlock('first-circle', 'unlock:first-circle', now(), 'friends', 1) <> 'accepted' then
    raise exception 'I am a member of a circle: first-circle should be accepted';
  end if;
  if public.submit_achievement_unlock('day-one-crew', 'unlock:day-one-crew', now(), 'friends', 1) <> 'accepted' then
    raise exception 'I founded a circle: day-one-crew should be accepted';
  end if;
  if public.submit_achievement_unlock('pod-power', 'unlock:pod-power', now(), 'friends', 1) <> 'accepted' then
    raise exception 'a collective challenge I contributed to reached its target: pod-power should be accepted';
  end if;
  if public.submit_achievement_unlock('challenge-finisher', 'unlock:challenge-finisher', now(), 'friends', 1) <> 'accepted' then
    raise exception 'challenge-finisher should be accepted with a finished challenge';
  end if;
end;
$$;

-- Someone with no circle, no challenge and no friends cannot claim them.
select set_config('request.jwt.claim.sub', 'b7000000-0000-4000-8000-00000000000b', true);
do $$
declare
  id text;
begin
  for id in select unnest(array['first-pod', 'first-circle', 'day-one-crew', 'pod-power', 'challenge-finisher']) loop
    if public.submit_achievement_unlock(id, 'unlock:' || id, now(), 'friends', 1) <> 'rejected' then
      raise exception 'a claim of % with no data behind it was accepted', id;
    end if;
  end loop;
end;
$$;

-- Health: the unlock can be stored as a bare unlock, never its inputs; progress for it is refused.
select set_config('request.jwt.claim.sub', 'a7000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if public.submit_achievement_unlock('road-runner', 'unlock:road-runner', now(), 'private', 1) <> 'accepted' then
    raise exception 'a private health unlock should be stored as a bare unlock';
  end if;
  if public.report_achievement_progress('road-runner', 50000) then
    raise exception 'progress for a health achievement was accepted';
  end if;
  if public.report_achievement_progress('gym-regular', 10) or public.report_achievement_progress('at-peace', 10) then
    raise exception 'progress for a health achievement was accepted';
  end if;
  if not public.report_achievement_progress('seven-days', 5) then
    raise exception 'progress for an ordinary achievement was refused';
  end if;
  perform public.report_achievement_progress('seven-days', 2);
  if (select progress from public.achievement_progress where achievement_id = 'seven-days' and user_id = 'a7000000-0000-4000-8000-00000000000a') <> 5 then
    raise exception 'progress went backwards';
  end if;
  perform public.report_achievement_progress('seven-days', 500);
  if (select progress from public.achievement_progress where achievement_id = 'seven-days' and user_id = 'a7000000-0000-4000-8000-00000000000a') <> 7 then
    raise exception 'progress was not capped at the target';
  end if;
  -- Events: only checkable social facts, only mine, only once.
  if public.record_achievement_events(jsonb_build_array(
      jsonb_build_object('kind', 'circle_created', 'key', 'circle-created:one', 'subject', 'f7000000-0000-4000-8000-000000000001', 'occurred_at', now()),
      jsonb_build_object('kind', 'circle_created', 'key', 'circle-created:other', 'subject', 'f7000000-0000-4000-8000-000000000002', 'occurred_at', now()),
      jsonb_build_object('kind', 'steps', 'key', 'health:steps:2026-12-01', 'subject', gen_random_uuid(), 'occurred_at', now())
  )) <> 1 then
    raise exception 'only my own circle should have been recorded';
  end if;
  if public.record_achievement_events(jsonb_build_array(
      jsonb_build_object('kind', 'circle_created', 'key', 'circle-created:one', 'subject', 'f7000000-0000-4000-8000-000000000001', 'occurred_at', now())
  )) <> 0 then
    raise exception 'the same event was recorded twice';
  end if;
  if public.record_achievement_events(jsonb_build_array(
      jsonb_build_object('kind', 'challenge_completed', 'key', 'challenge-completed:ok', 'subject', 'c7a00000-0000-4000-8000-000000000001', 'occurred_at', now()),
      jsonb_build_object('kind', 'challenge_completed', 'key', 'challenge-completed:not-yet', 'subject', 'c7a00000-0000-4000-8000-000000000002', 'occurred_at', now())
  )) <> 1 then
    raise exception 'only the finished challenge should have been recorded';
  end if;
  begin
    insert into public.achievement_events (user_id, idempotency_key, kind, subject_id, occurred_at)
    values ('a7000000-0000-4000-8000-00000000000a', 'x', 'steps', gen_random_uuid(), now());
    raise exception 'a health event kind was insertable';
  exception when insufficient_privilege or check_violation then
    null;
  end;
end;
$$;

-- Tables are not writable by the API roles.
do $$
begin
  begin
    insert into public.user_achievements (user_id, achievement_id, unlocked_at, definition_version, idempotency_key)
    values ('a7000000-0000-4000-8000-00000000000a', 'century-club', now(), 1, 'unlock:century-club');
    raise exception 'a direct insert into user_achievements worked';
  exception when insufficient_privilege then
    null;
  end;
  begin
    update public.user_achievements set unlocked_at = now() - interval '9 years';
    raise exception 'a direct update of user_achievements worked';
  exception when insufficient_privilege then
    null;
  end;
  begin
    delete from public.user_achievements;
    raise exception 'a direct delete of user_achievements worked';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

-- Visibility. Friends-only unlocks are seen by accepted friends; private ones by nobody else; circle
-- ones by circle mates; never by a stranger, and never by someone I blocked.
do $$
begin
  perform public.submit_achievement_unlock('first-pod', 'unlock:first-pod', now(), 'circles', 1);
end;
$$;

select set_config('request.jwt.claim.sub', 'b7000000-0000-4000-8000-00000000000b', true);
do $$
declare
  seen text[];
begin
  select array_agg(achievement_id order by achievement_id) into seen
  from public.user_achievements where user_id = 'a7000000-0000-4000-8000-00000000000a';
  if seen is null or not ('seven-days' = any (seen)) then
    raise exception 'a friend should see friends-only unlocks, saw %', seen;
  end if;
  if 'first-goal' = any (seen) or 'road-runner' = any (seen) then
    raise exception 'a friend saw a private unlock: %', seen;
  end if;
  if 'first-pod' = any (seen) then
    raise exception 'a friend who shares no circle saw a circles-only unlock';
  end if;
  if exists (select 1 from public.achievement_progress where user_id = 'a7000000-0000-4000-8000-00000000000a') then
    raise exception 'a friend saw progress counts';
  end if;
  if exists (select 1 from public.achievement_events where user_id = 'a7000000-0000-4000-8000-00000000000a') then
    raise exception 'a friend saw achievement events';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'c7000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if exists (select 1 from public.user_achievements where user_id = 'a7000000-0000-4000-8000-00000000000a') then
    raise exception 'a stranger saw someone''s achievements';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'e7000000-0000-4000-8000-00000000000e', true);
do $$
declare
  seen text[];
begin
  select array_agg(achievement_id) into seen from public.user_achievements where user_id = 'a7000000-0000-4000-8000-00000000000a';
  if seen is distinct from array['first-pod'] then
    raise exception 'a circle mate should see exactly the circles-visible unlock, saw %', seen;
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'd7000000-0000-4000-8000-00000000000d', true);
do $$
begin
  if exists (select 1 from public.user_achievements where user_id = 'a7000000-0000-4000-8000-00000000000a') then
    raise exception 'someone I blocked saw my achievements';
  end if;
end;
$$;

-- The anonymous role has no access at all.
reset role;
set local role anon;
do $$
begin
  begin
    perform count(*) from public.achievement_definitions;
    raise exception 'the anonymous role can read the catalog';
  exception when insufficient_privilege then
    null;
  end;
  begin
    perform public.submit_achievement_unlock('first-goal', 'unlock:first-goal', now(), 'private', 1);
    raise exception 'the anonymous role can submit an unlock';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

-- Deleting the account removes everything it earned.
reset role;
do $$
begin
  if not exists (select 1 from public.user_achievements where user_id = 'a7000000-0000-4000-8000-00000000000a') then
    raise exception 'fixture: expected rows before deletion';
  end if;
  delete from auth.users where id = 'a7000000-0000-4000-8000-00000000000a';
  if exists (select 1 from public.user_achievements where user_id = 'a7000000-0000-4000-8000-00000000000a')
     or exists (select 1 from public.achievement_progress where user_id = 'a7000000-0000-4000-8000-00000000000a')
     or exists (select 1 from public.achievement_events where user_id = 'a7000000-0000-4000-8000-00000000000a') then
    raise exception 'account deletion left achievement rows behind';
  end if;
end;
$$;

rollback;
\echo 'achievements: all checks passed'
