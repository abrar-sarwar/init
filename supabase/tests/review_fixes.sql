-- Review fixes (migration 0028): one named check per verified server finding. Every check records a row in a temp
-- table instead of aborting, so a run on a schema WITHOUT 0028 lists every flaw (the findings reproduce first).
--   A1  legacy challenges forged by two accounts in minutes (pod-power / challenge-finisher)
--   A3  the ceiling guard must never disqualify an honest over-achiever; the per-day value is clamped, not refused
--   A3b "Everyone in" tie-break is deterministic: earliest day, then smallest commitment id
--   A4  can_see_cosmetics: left or removed challenge members no longer see each other's cosmetics
--   A5  claim_circle_member_reward is throttled; stale circle_evaluation_runs are pruned by the contribution hook
--   A6  group commitments are not part of the legacy challenge list and cannot be accepted through respond_to_challenge
--   A7  a weekly Together commitment can complete 'First one together' (every judged full week met the shared target)
--   A8  evaluate_circle_achievements answers -1 ("throttled", not an error) on the 31st call in an hour
-- Run on a disposable local database after applying every migration; it rolls back.
begin;

create temp table chk (name text, ok boolean);
grant all on chk to public;

-- Users: a..f and 1..9, one uuid each: <c>5000000-0000-4000-8000-00000000000<c>
insert into auth.users (id)
select (c || '5000000-0000-4000-8000-00000000000' || c)::uuid from unnest(string_to_array('a,b,c,d,e,f,1,2,3,4,5,6,7,8,9', ',')) as c;

create function pg_temp.uid(c text) returns uuid language sql as $f$ select (c || '5000000-0000-4000-8000-00000000000' || c)::uuid $f$;
create function pg_temp.as_user(c text) returns void language sql as $f$ select set_config('request.jwt.claim.sub', pg_temp.uid(c)::text, true) $f$;
create function pg_temp.utc_today() returns date language sql as $f$ select (now() at time zone 'UTC')::date $f$;
create function pg_temp.noon(day date) returns timestamptz language sql as $f$ select (day::timestamp + interval '12 hours') at time zone 'UTC' $f$;
create function pg_temp.member_zone(c uuid, u uuid) returns text language sql security definer as
  $f$ select coalesce(time_zone, '') from public.challenge_members where challenge_id = c and user_id = u $f$;
create function pg_temp.has_member(c uuid, u uuid) returns boolean language sql security definer as
  $f$ select exists (select 1 from public.challenge_members where challenge_id = c and user_id = u) $f$;
create function pg_temp.stored_value(c uuid, u uuid, d date) returns numeric language sql security definer as
  $f$ select value from public.commitment_contributions where challenge_id = c and user_id = u and day = d $f$;

-- ============================================================================================================
-- A1 fixtures (legacy challenges: start_day null). today = D (UTC). Offsets are UTC dates.
-- ============================================================================================================
create function pg_temp.legacy(n int, creator text, tgt numeric, created timestamptz, members text[]) returns uuid language plpgsql as $f$
declare cid uuid := ('1a100000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid; m text;
begin
  insert into public.group_challenges (id, creator_id, title, kind, measure, target, starts_at, ends_at, created_at)
  values (cid, pg_temp.uid(creator), 'Legacy ' || n, 'collective', '{"x":1}'::jsonb, tgt, created - interval '1 minute', now() + interval '20 days', created);
  foreach m in array members loop
    insert into public.challenge_members (challenge_id, user_id) values (cid, pg_temp.uid(m));
  end loop;
  return cid;
end $f$;
create function pg_temp.contribute(cid uuid, who text, days int[], amount numeric) returns void language plpgsql as $f$
declare o int;
begin
  foreach o in array days loop
    insert into public.challenge_contributions (challenge_id, user_id, entry_id, amount, recorded_at)
    values (cid, pg_temp.uid(who), gen_random_uuid(), amount, pg_temp.noon(pg_temp.utc_today() - o));
  end loop;
end $f$;

do $$
declare k uuid;
begin
  -- k1: a and b, three days each, started ten days ago, target reached.  The legitimate path still works.
  k := pg_temp.legacy(1, 'a', 100, now() - interval '10 days', array['a', 'b']);
  perform pg_temp.contribute(k, 'a', array[5, 4, 3], 20); perform pg_temp.contribute(k, 'b', array[5, 4, 3], 20);
  -- k3: e has three days, f has only two: f is not a real contributor, so there is only one.
  k := pg_temp.legacy(3, 'e', 100, now() - interval '10 days', array['e', 'f']);
  perform pg_temp.contribute(k, 'e', array[5, 4, 3], 60); perform pg_temp.contribute(k, 'f', array[5, 4], 60);
  -- k4 / k5: the 24 hour creation lead at its boundary. Contributions on the UTC days D-3, D-2, D-1.
  -- k4 created exactly 24 h before D-3 began: all three days count.  k5 one minute later: D-3 does not, two days remain.
  k := pg_temp.legacy(4, '1', 10, (pg_temp.utc_today() - 4)::timestamp at time zone 'UTC', array['1', '2']);
  perform pg_temp.contribute(k, '1', array[3, 2, 1], 20); perform pg_temp.contribute(k, '2', array[3, 2, 1], 20);
  k := pg_temp.legacy(5, '3', 10, (pg_temp.utc_today() - 4)::timestamp at time zone 'UTC' + interval '1 minute', array['3', '4']);
  perform pg_temp.contribute(k, '3', array[3, 2, 1], 20); perform pg_temp.contribute(k, '4', array[3, 2, 1], 20);
end;
$$;
insert into public.friendships (requester_id, recipient_id, accepted_at) values (pg_temp.uid('c'), pg_temp.uid('d'), now());

set local role authenticated;

-- The attack: two accounts of one person, one sitting, through the real API.
select pg_temp.as_user('c');
do $$
declare r1 text; r2 text;
begin
  perform public.create_group_challenge('1a100000-0000-4000-8000-000000000002', 'Pair', '', 'collective', '{"x":1}', 1, '{}', null, now(), now() + interval '5 days');
  perform public.invite_to_challenge('1a100000-0000-4000-8000-000000000002', array[pg_temp.uid('d')]);
  perform public.record_challenge_contribution('1a100000-0000-4000-8000-000000000002', gen_random_uuid(), 5, now());
  perform pg_temp.as_user('d');
  perform public.respond_to_challenge('1a100000-0000-4000-8000-000000000002', true);
  perform public.record_challenge_contribution('1a100000-0000-4000-8000-000000000002', gen_random_uuid(), 5, now());
  r1 := public.submit_achievement_unlock('pod-power', 'unlock:pod-power', now(), 'private', 1);
  r2 := public.submit_achievement_unlock('challenge-finisher', 'unlock:challenge-finisher', now(), 'private', 1);
  insert into chk values ('A1 two accounts in one sitting cannot earn pod-power', r1 = 'rejected');
  insert into chk values ('A1 two accounts in one sitting cannot earn challenge-finisher', r2 = 'rejected');
end;
$$;
do $$
declare r text;
begin
  perform pg_temp.as_user('a');
  r := public.submit_achievement_unlock('pod-power', 'unlock:pod-power', now(), 'private', 1);
  insert into chk values ('A1 two real contributors with three days each, target reached: pod-power accepted', r = 'accepted');
  r := public.submit_achievement_unlock('challenge-finisher', 'unlock:challenge-finisher', now(), 'private', 1);
  insert into chk values ('A1 ... and challenge-finisher accepted', r = 'accepted');
  perform pg_temp.as_user('b');
  r := public.submit_achievement_unlock('challenge-finisher', 'unlock:challenge-finisher', now(), 'private', 1);
  insert into chk values ('A1 the other real contributor is accepted too', r = 'accepted');
  perform pg_temp.as_user('e');
  r := public.submit_achievement_unlock('pod-power', 'unlock:pod-power', now(), 'private', 1);
  insert into chk values ('A1 only one contributor has three days: pod-power rejected', r = 'rejected');
  r := public.submit_achievement_unlock('challenge-finisher', 'unlock:challenge-finisher', now(), 'private', 1);
  insert into chk values ('A1 only one contributor has three days: challenge-finisher rejected', r = 'rejected');
  perform pg_temp.as_user('f');
  r := public.submit_achievement_unlock('challenge-finisher', 'unlock:challenge-finisher', now(), 'private', 1);
  insert into chk values ('A1 the contributor with two days is rejected', r = 'rejected');
  perform pg_temp.as_user('1');
  r := public.submit_achievement_unlock('pod-power', 'unlock:pod-power', now(), 'private', 1);
  insert into chk values ('A1 creation lead: a day beginning exactly 24 h after creation counts (n)', r = 'accepted');
  perform pg_temp.as_user('3');
  r := public.submit_achievement_unlock('pod-power', 'unlock:pod-power', now(), 'private', 1);
  insert into chk values ('A1 creation lead: one minute short, only two days count (n-1)', r = 'rejected');
end;
$$;

-- ============================================================================================================
-- A4: can_see_cosmetics only between CURRENT challenge members
-- ============================================================================================================
reset role;
insert into public.group_challenges (id, creator_id, title, kind, measure, target, starts_at, ends_at)
values ('4a400000-0000-4000-8000-000000000001', pg_temp.uid('5'), 'Cosmetics room', 'parallel', '{"x":1}', 0, now() - interval '1 day', now() + interval '9 days');
insert into public.challenge_members (challenge_id, user_id, state, left_at) values
  ('4a400000-0000-4000-8000-000000000001', pg_temp.uid('5'), 'joined', null),
  ('4a400000-0000-4000-8000-000000000001', pg_temp.uid('6'), 'joined', null),
  ('4a400000-0000-4000-8000-000000000001', pg_temp.uid('7'), 'paused', null),
  ('4a400000-0000-4000-8000-000000000001', pg_temp.uid('8'), 'left', now()),
  ('4a400000-0000-4000-8000-000000000001', pg_temp.uid('9'), 'removed', now());
insert into public.cosmetic_inventory (user_id, cosmetic_ref, source_type, source_ref, grant_key, verified)
select pg_temp.uid(c), 'profileframe:finisher', 'achievement', 'challenge-finisher', 'grant:profileframe:finisher:achievement:challenge-finisher', true
from unnest(array['5', '6', '7', '8', '9']) as c;
update public.profiles set equipped_frame_id = 'profileframe:finisher' where id in (select pg_temp.uid(c) from unnest(array['5', '6', '7', '8', '9']) as c);
set local role authenticated;
create function pg_temp.sees(viewer text, owner_code text) returns boolean language plpgsql as $f$
declare seen text;
begin
  perform pg_temp.as_user(viewer);
  select p.equipped_frame_id into seen from public.public_profiles p where p.id = pg_temp.uid(owner_code);
  return seen is not null;
end $f$;
do $$
begin
  insert into chk values ('A4 a current co-member still sees my equipped frame', pg_temp.sees('5', '6'));
  insert into chk values ('A4 a paused co-member still counts as current', pg_temp.sees('5', '7'));
  insert into chk values ('A4 a member who left is no longer seen', not pg_temp.sees('5', '8'));
  insert into chk values ('A4 a removed member is no longer seen', not pg_temp.sees('5', '9'));
  insert into chk values ('A4 the one who left no longer sees the current member', not pg_temp.sees('8', '5'));
  insert into chk values ('A4 the removed one no longer sees the current member', not pg_temp.sees('9', '6'));
  insert into chk values ('A4 everybody sees their own', pg_temp.sees('8', '8'));
end;
$$;

-- ============================================================================================================
-- A6: group commitments are not legacy challenges
-- ============================================================================================================
reset role;
insert into public.circles (id, owner_id, name, visibility) values ('f6500000-0000-4000-8000-000000000001', pg_temp.uid('5'), 'Legacy list circle', 'private');
select pg_temp.as_user('5');
insert into public.circle_members (circle_id, user_id, role) values ('f6500000-0000-4000-8000-000000000001', pg_temp.uid('6'), 'member');
-- A legacy challenge (no start day) with a pending invitation for 6.
insert into public.group_challenges (id, creator_id, title, kind, measure, target, starts_at, ends_at)
values ('1a600000-0000-4000-8000-000000000009', pg_temp.uid('5'), 'Legacy for six', 'collective', '{"x":1}', 100, now(), now() + interval '9 days');
insert into public.challenge_members (challenge_id, user_id) values ('1a600000-0000-4000-8000-000000000009', pg_temp.uid('5'));
insert into public.challenge_invitations (challenge_id, invitee_id, invited_by) values ('1a600000-0000-4000-8000-000000000009', pg_temp.uid('6'), pg_temp.uid('5'));
set local role authenticated;
select pg_temp.as_user('5');
select public.create_group_commitment('1a600000-0000-4000-8000-000000000001', 'Steps together', '', 'together', 'healthkit.steps', '{}', '{fitness}',
  'f6500000-0000-4000-8000-000000000001', 100, 'weekly', 10, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null);
do $$
declare ok boolean; msg text; state text;
begin
  perform pg_temp.as_user('6');
  insert into chk values ('A6 the invitee sees the commitment in list_group_commitments / invitations (the right place)',
    exists (select 1 from public.list_my_commitment_invitations() where id = '1a600000-0000-4000-8000-000000000001'));
  insert into chk values ('A6 the legacy list does NOT repeat a commitment',
    not exists (select 1 from public.list_group_challenges() where id = '1a600000-0000-4000-8000-000000000001'));
  insert into chk values ('A6 the legacy list still shows a real legacy challenge',
    exists (select 1 from public.list_group_challenges() where id = '1a600000-0000-4000-8000-000000000009'));
  begin
    ok := public.respond_to_challenge('1a600000-0000-4000-8000-000000000001', true);
    msg := 'no error';
  exception when others then
    ok := false; msg := sqlerrm;
  end;
  insert into chk values ('A6 respond_to_challenge(true) refuses a commitment with a clear error (' || msg || ')',
    ok is not true and msg like '%join_group_commitment%');
  insert into chk values ('A6 ... and no default-valued member row was created',
    not pg_temp.has_member('1a600000-0000-4000-8000-000000000001', pg_temp.uid('6')));
  insert into chk values ('A6 joining a commitment goes through join_group_commitment (own zone and sharing)',
    public.join_group_commitment('1a600000-0000-4000-8000-000000000001', 'America/New_York', 'completion_only', false, null));
  state := pg_temp.member_zone('1a600000-0000-4000-8000-000000000001', pg_temp.uid('6'));
  insert into chk values ('A6 ... with the member''s zone, not UTC', state = 'America/New_York');
  insert into chk values ('A6 a real legacy challenge is still accepted through respond_to_challenge',
    public.respond_to_challenge('1a600000-0000-4000-8000-000000000009', true));
end;
$$;
-- Declining a commitment invitation still works through respond_to_challenge(false).
reset role;
select pg_temp.as_user('5');
insert into public.circle_members (circle_id, user_id, role) values ('f6500000-0000-4000-8000-000000000001', pg_temp.uid('7'), 'member');
insert into public.challenge_invitations (challenge_id, invitee_id, invited_by) values ('1a600000-0000-4000-8000-000000000001', pg_temp.uid('7'), pg_temp.uid('5'));
set local role authenticated;
select pg_temp.as_user('7');
do $$
begin
  insert into chk values ('A6 declining a commitment invitation still works', public.respond_to_challenge('1a600000-0000-4000-8000-000000000001', false));
end;
$$;

-- ============================================================================================================
-- A3: clamp, never disqualify
-- ============================================================================================================
select pg_temp.as_user('5');
do $$
declare ok boolean; stored numeric;
begin
  -- commitment 1a6...01 has daily target 10 (cap 100); the creator (5) is a member.
  ok := public.record_commitment_contribution('1a600000-0000-4000-8000-000000000001', pg_temp.utc_today(), 120, false);
  stored := pg_temp.stored_value('1a600000-0000-4000-8000-000000000001', pg_temp.uid('5'), pg_temp.utc_today());
  insert into chk values ('A3 a day at 12x the target (a 12 km run against a 1 km target) is accepted, not refused', ok);
  insert into chk values ('A3 ... and stored at the per-day cap (100), not 120', stored = 100);
  ok := public.record_commitment_contribution('1a600000-0000-4000-8000-000000000001', pg_temp.utc_today(), -1, false);
  insert into chk values ('A3 a negative value is still refused', ok is not true);
end;
$$;

-- ============================================================================================================
-- Circle fixtures for A3b, A5, A7 (days from a Monday W0 = the Monday of current_date - 70 in UTC)
-- ============================================================================================================
reset role;
create function pg_temp.w0() returns date language sql as $f$ select date_trunc('week', pg_temp.utc_today() - 70)::date $f$;
create function pg_temp.circle(n int, owner_code text, extra text[]) returns uuid language plpgsql as $f$
declare cid uuid := ('f6500000-0000-4000-8000-0000000001' || lpad(n::text, 2, '0'))::uuid; m text;
begin
  insert into public.circles (id, owner_id, name, visibility) values (cid, pg_temp.uid(owner_code), 'Circle ' || n, 'private');
  perform set_config('request.jwt.claim.sub', pg_temp.uid(owner_code)::text, true);
  foreach m in array extra loop
    insert into public.circle_members (circle_id, user_id, role) values (cid, pg_temp.uid(m), 'member');
  end loop;
  return cid;
end $f$;
-- kind: collective | parallel. period: overall | weekly. first/last: day offsets from W0.
create function pg_temp.commit(n int, owner_code text, cid uuid, k text, period text, first_off int, last_off int, tgt numeric, members text[])
returns uuid language plpgsql as $f$
declare id uuid := ('c6a00000-0000-4000-8000-0000000001' || lpad(n::text, 2, '0'))::uuid; m text;
begin
  insert into public.group_challenges (id, creator_id, circle_id, title, kind, measure, target, starts_at, ends_at, created_at,
                                       start_day, end_day, daily_target, target_period)
  values (id, pg_temp.uid(owner_code), cid, 'Commitment ' || n, k, '{"commitment":{}}'::jsonb, tgt,
          (pg_temp.w0() + first_off)::timestamp at time zone 'Etc/GMT-14', (pg_temp.w0() + last_off + 1)::timestamp at time zone 'Etc/GMT+12',
          now() - interval '100 days', pg_temp.w0() + first_off, pg_temp.w0() + last_off, 1, period);
  foreach m in array members loop
    insert into public.challenge_members (challenge_id, user_id, joined_at, time_zone)
    values (id, pg_temp.uid(m), now() - interval '95 days', 'UTC');
  end loop;
  return id;
end $f$;
create function pg_temp.keep(cid uuid, m text, from_off int, to_off int, val numeric default 1) returns void language sql as $f$
  insert into public.commitment_contributions (challenge_id, user_id, day, idempotency_key, value, completed)
  select cid, pg_temp.uid(m), pg_temp.w0() + o, cid::text || '|' || m || '|' || o, val, true
  from generate_series(from_off, to_off) as o
  on conflict (challenge_id, user_id, day) do nothing;
$f$;

do $$
declare c uuid; k uuid;
begin
  -- A7. Weekly Together, shared target 10 per week, four full weeks (offsets 0..27), a and b keep every day (value 1: 14 a week).
  c := pg_temp.circle(1, 'a', array['b']); k := pg_temp.commit(1, 'a', c, 'collective', 'weekly', 0, 27, 10, array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 27); perform pg_temp.keep(k, 'b', 0, 27);
  -- 2  week three one short of the target (a 4 + b 5 = 9): the commitment is not complete (n-1 weeks met).
  c := pg_temp.circle(2, 'a', array['b']); k := pg_temp.commit(2, 'a', c, 'collective', 'weekly', 0, 27, 10, array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 13); perform pg_temp.keep(k, 'b', 0, 13); perform pg_temp.keep(k, 'a', 21, 27); perform pg_temp.keep(k, 'b', 21, 27);
  perform pg_temp.keep(k, 'a', 14, 17); perform pg_temp.keep(k, 'b', 14, 18);
  -- 3  exactly the target in every week (5 + 5): met (n).  Rest days: each member rests two days a week.
  c := pg_temp.circle(3, 'a', array['b']); k := pg_temp.commit(3, 'a', c, 'collective', 'weekly', 0, 27, 10, array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 4); perform pg_temp.keep(k, 'b', 0, 4);
  perform pg_temp.keep(k, 'a', 7, 11); perform pg_temp.keep(k, 'b', 7, 11);
  perform pg_temp.keep(k, 'a', 14, 18); perform pg_temp.keep(k, 'b', 14, 18);
  perform pg_temp.keep(k, 'a', 21, 25); perform pg_temp.keep(k, 'b', 21, 25);
  -- 4  the window ends on a Wednesday (offset 30): four full weeks met, the partial last week has nothing: still complete.
  c := pg_temp.circle(4, 'a', array['b']); k := pg_temp.commit(4, 'a', c, 'collective', 'weekly', 0, 30, 10, array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 27); perform pg_temp.keep(k, 'b', 0, 27);
  -- 5  the end day is still in the future: not complete yet, however well it is going.
  c := pg_temp.circle(5, 'a', array['b']); k := pg_temp.commit(5, 'a', c, 'collective', 'weekly', 0, 80, 10, array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 27); perform pg_temp.keep(k, 'b', 0, 27);
  -- 6  a window with no full week (offsets 2..8 covers Wed to Tue): nothing to judge, so it is not complete.
  c := pg_temp.circle(6, 'a', array['b']); k := pg_temp.commit(6, 'a', c, 'collective', 'weekly', 2, 8, 10, array['a', 'b']);
  perform pg_temp.keep(k, 'a', 2, 8); perform pg_temp.keep(k, 'b', 2, 8);
  -- 7  week two paused by BOTH members (nobody expected): the week is neutral, the others are met: complete.
  c := pg_temp.circle(7, 'a', array['b']); k := pg_temp.commit(7, 'a', c, 'collective', 'weekly', 0, 27, 10, array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 6); perform pg_temp.keep(k, 'b', 0, 6);
  perform pg_temp.keep(k, 'a', 14, 27); perform pg_temp.keep(k, 'b', 14, 27);
  update public.challenge_members set pauses = jsonb_build_array(jsonb_build_object('from', to_char(pg_temp.w0() + 7, 'YYYY-MM-DD'), 'through', to_char(pg_temp.w0() + 13, 'YYYY-MM-DD')))
    where challenge_id = k;
  -- 8  week two paused by b only; a alone meets the target (a keeps with value 2: 14): that week is judged and met: complete.
  c := pg_temp.circle(8, 'a', array['b']); k := pg_temp.commit(8, 'a', c, 'collective', 'weekly', 0, 27, 10, array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 27, 2); perform pg_temp.keep(k, 'b', 0, 6); perform pg_temp.keep(k, 'b', 14, 27);
  update public.challenge_members set pauses = jsonb_build_array(jsonb_build_object('from', to_char(pg_temp.w0() + 7, 'YYYY-MM-DD'), 'through', to_char(pg_temp.w0() + 13, 'YYYY-MM-DD')))
    where challenge_id = k and user_id = pg_temp.uid('b');
  -- 9  b joins in week three; a alone carries weeks one and two (value 2: 14 a week): joining mid-way never lowers the bar: complete.
  c := pg_temp.circle(9, 'a', array['b']); k := pg_temp.commit(9, 'a', c, 'collective', 'weekly', 0, 27, 10, array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 27, 2); perform pg_temp.keep(k, 'b', 14, 27);
  update public.challenge_members set joined_at = (pg_temp.w0() + 14)::timestamp at time zone 'UTC' where challenge_id = k and user_id = pg_temp.uid('b');
  -- 10 only one real member (a alone, every day, every week met): a solo weekly commitment unlocks nothing.
  c := pg_temp.circle(10, 'a', '{}'::text[]); k := pg_temp.commit(10, 'a', c, 'collective', 'weekly', 0, 27, 10, array['a']);
  perform pg_temp.keep(k, 'a', 0, 27, 2);

  -- A3b. Everyone in on the same earliest day (offset 5) in TWO commitments of one circle: the smaller commitment id wins.
  -- Commitment 11 (smaller id) starts at offset 3 (span 3 on day 5), commitment 12 at offset 0 (span 6 on day 5).
  c := pg_temp.circle(11, 'a', array['b', 'c']);
  k := pg_temp.commit(11, 'a', c, 'parallel', 'overall', 3, 20, 0, array['a', 'b', 'c']);
  perform pg_temp.keep(k, 'a', 5, 10, 0); perform pg_temp.keep(k, 'b', 5, 10, 0); perform pg_temp.keep(k, 'c', 5, 10, 0);
  k := pg_temp.commit(12, 'a', c, 'parallel', 'overall', 0, 20, 0, array['a', 'b', 'c']);
  perform pg_temp.keep(k, 'a', 5, 10, 0); perform pg_temp.keep(k, 'b', 5, 10, 0); perform pg_temp.keep(k, 'c', 5, 10, 0);
  -- one more member day before: nobody else kept offsets 0..4 in commitment 12, so they are 'expected and missed' there:
  -- (everyone-in cares about days where all expected members kept it; offset 5 is the first such day in both)
end;
$$;

set local role authenticated;
do $$
declare c uuid; n integer; unlocked text[];
begin
  perform pg_temp.as_user('a');
  for i in 1 .. 10 loop
    c := ('f6500000-0000-4000-8000-0000000001' || lpad(i::text, 2, '0'))::uuid;
    perform public.evaluate_circle_achievements(c);
  end loop;
  insert into chk values ('A7 weekly Together, every full week met: First one together unlocks',
    exists (select 1 from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000101' and achievement_id = 'circle-first-commitment'));
  insert into chk values ('A7 ... and it records the commitment (so members get their personal credit)',
    (select commitment_id from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000101' and achievement_id = 'circle-first-commitment') = 'c6a00000-0000-4000-8000-000000000101');
  insert into chk values ('A7 one full week below target (n-1 of n weeks met): not complete, nothing said about a miss',
    not exists (select 1 from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000102' and achievement_id = 'circle-first-commitment'));
  insert into chk values ('A7 exactly the target in every week is met (and rest days are neutral)',
    exists (select 1 from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000103' and achievement_id = 'circle-first-commitment'));
  insert into chk values ('A7 a partial last week is never judged',
    exists (select 1 from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000104' and achievement_id = 'circle-first-commitment'));
  insert into chk values ('A7 not complete before the end day has passed',
    not exists (select 1 from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000105' and achievement_id = 'circle-first-commitment'));
  insert into chk values ('A7 a window with no full week has nothing to judge: not complete',
    not exists (select 1 from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000106' and achievement_id = 'circle-first-commitment'));
  insert into chk values ('A7 a week paused by everyone is neutral',
    exists (select 1 from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000107' and achievement_id = 'circle-first-commitment'));
  insert into chk values ('A7 a week paused by one member is still judged, and met by the other',
    exists (select 1 from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000108' and achievement_id = 'circle-first-commitment'));
  insert into chk values ('A7 a member joining mid-way does not change the bar',
    exists (select 1 from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000109' and achievement_id = 'circle-first-commitment'));
  insert into chk values ('A7 a solo weekly commitment unlocks nothing (two real members still needed)',
    not exists (select 1 from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000110' and achievement_id = 'circle-first-commitment'));

  perform public.evaluate_circle_achievements('f6500000-0000-4000-8000-000000000111');
  insert into chk values ('A3b everyone in on a tied day: the smaller commitment id decides (span 3 = day 5 of a commitment that began on day 3)',
    (select (evidence ->> 'days')::int from public.circle_achievements where circle_id = 'f6500000-0000-4000-8000-000000000111' and achievement_id = 'circle-everyone-in') = 3);
end;
$$;

-- ============================================================================================================
-- A5: claim throttle and pruning of old evaluation runs
-- ============================================================================================================
reset role;
-- circle 13: a member (b) holds no real days; the circle holds 'circle-steady-week' (profile reward banner).
do $$
declare c uuid;
begin
  c := pg_temp.circle(13, 'a', array['b']);
  insert into public.circle_achievements (circle_id, achievement_id, definition_version, evidence)
  values (c, 'circle-steady-week', 1, '{"members":2,"days":7,"version":1}');
  -- circle 14: holds only an achievement with no profile reward: the claim answers at once, with no bookkeeping.
  c := pg_temp.circle(14, 'a', array['b']);
  insert into public.circle_achievements (circle_id, achievement_id, definition_version, evidence)
  values (c, 'circle-days-25', 1, '{"members":2,"days":25,"version":1}');
end;
$$;
set local role authenticated;
select pg_temp.as_user('b');
do $$
declare r text; last_r text;
begin
  for i in 1 .. 10 loop
    r := public.claim_circle_member_reward('f6500000-0000-4000-8000-000000000113', 'circle-steady-week');
  end loop;
  insert into chk values ('A5 a member with no real days is rejected (the heavy check)', r = 'rejected');
  last_r := public.claim_circle_member_reward('f6500000-0000-4000-8000-000000000113', 'circle-steady-week');
  insert into chk values ('A5 the 11th claim in an hour on one circle answers throttled (not an error)', last_r = 'throttled');
  r := public.claim_circle_member_reward('f6500000-0000-4000-8000-000000000114', 'circle-days-25');
  insert into chk values ('A5 an achievement with no profile reward is rejected without using the budget', r = 'rejected');
end;
$$;
reset role;
-- pruning: three-day-old runs of other people are removed by the contribution hook.
insert into public.circle_evaluation_runs (user_id, circle_id, ran_at) values
  (pg_temp.uid('a'), 'f6500000-0000-4000-8000-000000000113', now() - interval '3 days'),
  (pg_temp.uid('b'), 'f6500000-0000-4000-8000-000000000113', now() - interval '3 days'),
  (pg_temp.uid('b'), 'f6500000-0000-4000-8000-000000000113', now() - interval '10 minutes');
-- delete the ten-minute-old row's effect on the one-a-minute throttle: it is older than a minute, so the hook still runs.
set local role authenticated;
select pg_temp.as_user('a');
do $$
declare cid uuid := '5a500000-0000-4000-8000-000000000001'; ok boolean; stale integer;
begin
  perform public.create_group_commitment(cid, 'Hook', '', 'sideBySide', null, '{}', '{reading}', 'f6500000-0000-4000-8000-000000000113',
    0, 'overall', 1, 1, pg_temp.utc_today(), pg_temp.utc_today() + 10, 'UTC', 'completion_only', false, null);
  ok := public.record_commitment_contribution(cid, pg_temp.utc_today(), 0, true);
  insert into chk values ('A5 the contribution itself succeeded', ok);
end;
$$;
reset role;
do $$
begin
  insert into chk values ('A5 the contribution hook prunes runs older than two days (any member)',
    not exists (select 1 from public.circle_evaluation_runs r
                where r.circle_id = 'f6500000-0000-4000-8000-000000000113' and r.ran_at < now() - interval '2 days'));
  insert into chk values ('A5 ... and keeps recent ones',
    exists (select 1 from public.circle_evaluation_runs r where r.circle_id = 'f6500000-0000-4000-8000-000000000113' and r.ran_at > now() - interval '1 hour'));
end;
$$;

-- ============================================================================================================
-- A8: the throttled answer of evaluate_circle_achievements is -1, never an error
-- ============================================================================================================
set local role authenticated;
select pg_temp.as_user('a');
do $$
declare n integer; r integer;
begin
  for i in 1 .. 30 loop perform public.evaluate_circle_achievements('f6500000-0000-4000-8000-000000000110'); end loop;
  r := public.evaluate_circle_achievements('f6500000-0000-4000-8000-000000000110');
  insert into chk values ('A8 the 31st evaluation in an hour answers -1 (throttled), not an error', r = -1);
  perform pg_temp.as_user('d');
  insert into chk values ('A8 a non-member still gets null (not a member), distinct from -1',
    public.evaluate_circle_achievements('f6500000-0000-4000-8000-000000000110') is null);
end;
$$;

reset role;
do $$
declare bad text;
begin
  select string_agg(name, E'\n  ') into bad from chk where ok is not true;
  if bad is not null then
    raise exception E'review_fixes FAILED:\n  %', bad;
  end if;
  raise notice 'review_fixes: % checks, all passed', (select count(*) from chk);
end;
$$;

rollback;
\echo 'review_fixes: all checks passed'
