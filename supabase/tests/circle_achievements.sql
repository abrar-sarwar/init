-- Circle achievements (migration 0023): exact boundaries, anti-forgery, blocks, departures, idempotence, access,
-- decorations, deletion, rate limit, and the contribution hook. Impersonates users with request.jwt.claim.sub.
-- Run on a disposable local database only; it rolls back.
begin;

insert into auth.users (id) values
  ('a7000000-0000-4000-8000-00000000000a'), -- A, owner of every circle below
  ('b7000000-0000-4000-8000-00000000000b'), -- B
  ('c7000000-0000-4000-8000-00000000000c'), -- C
  ('d7000000-0000-4000-8000-00000000000d'); -- D, in no circle

create function pg_temp.expect(ok boolean, what text) returns void language plpgsql as
  $f$ begin if ok is not true then raise exception 'FAIL: %', what; end if; end $f$;

-- Offsets are days from `current_date - 60` (UTC); offset 0 is long over everywhere.
create function pg_temp.d(off int) returns date language sql as $f$ select current_date - 60 + off $f$;

create function pg_temp.uid(c text) returns uuid language sql as $f$ select (c || '7000000-0000-4000-8000-00000000000' || c)::uuid $f$;

-- A circle owned by A with the given extra members.
create function pg_temp.circle(n int, extra text[]) returns uuid language plpgsql as $f$
declare cid uuid := ('f7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid; m text;
begin
  insert into public.circles (id, owner_id, name, visibility) values (cid, pg_temp.uid('a'), 'Circle ' || n, 'private');
  perform set_config('request.jwt.claim.sub', pg_temp.uid('a')::text, true);
  foreach m in array extra loop
    insert into public.circle_members (circle_id, user_id, role) values (cid, pg_temp.uid(m), 'member');
  end loop;
  return cid;
end $f$;

-- A commitment of a circle: kind collective | parallel | competitive; created `created_ago` before now.
create function pg_temp.commit(n int, cid uuid, k text, members text[], created_ago interval default interval '70 days',
                               last_off int default 89, daily numeric default 10) returns uuid language plpgsql as $f$
declare id uuid := ('c7a00000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid; m text;
begin
  insert into public.group_challenges (id, creator_id, circle_id, title, kind, measure, target, starts_at, ends_at, created_at,
                                       start_day, end_day, daily_target)
  values (id, pg_temp.uid('a'), cid, 'Commitment ' || n, k, '{"commitment":{}}'::jsonb, case when k = 'collective' then 10 else 0 end,
          pg_temp.d(0)::timestamp at time zone 'Etc/GMT-14', (pg_temp.d(last_off) + 1)::timestamp at time zone 'Etc/GMT+12',
          now() - created_ago, pg_temp.d(0), pg_temp.d(last_off), daily);
  foreach m in array members loop
    insert into public.challenge_members (challenge_id, user_id, joined_at, time_zone, competitive_consent)
    values (id, pg_temp.uid(m), now() - interval '65 days', 'UTC', k = 'competitive');
  end loop;
  return id;
end $f$;

-- A member keeps (done) offsets from..to of a commitment.
create function pg_temp.keep(cid uuid, m text, from_off int, to_off int, val numeric default 0) returns void language sql as $f$
  insert into public.commitment_contributions (challenge_id, user_id, day, idempotency_key, value, completed)
  select cid, pg_temp.uid(m), pg_temp.d(o), cid::text || '|' || m || '|' || o, val, val = 0
  from generate_series(from_off, to_off) as o
  on conflict (challenge_id, user_id, day) do nothing;
$f$;

create function pg_temp.unlocked(c uuid) returns text[] language sql as
  $f$ select coalesce(array_agg(achievement_id order by achievement_id), '{}') from public.circle_achievements where circle_id = c $f$;
create function pg_temp.progress(c uuid, a text) returns integer language sql as
  $f$ select progress from public.circle_achievement_progress where circle_id = c and achievement_id = a $f$;

create function pg_temp.as_user(m text) returns void language sql as
  $f$ select set_config('request.jwt.claim.sub', pg_temp.uid(m)::text, true) $f$;

-- Seed, stage 1 (everything just below its boundary) -------------------------------------------------------------------------

do $$
declare
  c uuid; k uuid;
begin
  -- 1  steady week: both keep offsets 0..5 (six days).
  c := pg_temp.circle(1, array['b']); k := pg_temp.commit(1, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 5); perform pg_temp.keep(k, 'b', 0, 5);
  -- 2  a solo circle: A alone, sixty days.
  c := pg_temp.circle(2, '{}'::text[]); k := pg_temp.commit(2, c, 'parallel', array['a']);
  perform pg_temp.keep(k, 'a', 0, 59);
  -- 4  a blocked member: A and D keep eight days, A has blocked D.
  c := pg_temp.circle(4, array['d']); k := pg_temp.commit(4, c, 'parallel', array['a', 'd']);
  perform pg_temp.keep(k, 'a', 0, 7); perform pg_temp.keep(k, 'd', 0, 7);
  -- 5  B left on offset 3 (exit_day): days from then on are not B's, even if B has them.
  c := pg_temp.circle(5, array['b']); k := pg_temp.commit(5, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 9); perform pg_temp.keep(k, 'b', 0, 9);
  update public.challenge_members set state = 'left', left_at = now(), exit_day = pg_temp.d(3) where challenge_id = k and user_id = pg_temp.uid('b');
  -- 6  B was removed on offset 2: only two real days, so B is not a real member.
  c := pg_temp.circle(6, array['b']); k := pg_temp.commit(6, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 9); perform pg_temp.keep(k, 'b', 0, 9);
  update public.challenge_members set state = 'removed', left_at = now(), exit_day = pg_temp.d(2) where challenge_id = k and user_id = pg_temp.uid('b');
  -- 7  25 member-days: A 12 and B 12 = 24.
  c := pg_temp.circle(7, array['b']); k := pg_temp.commit(7, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 11); perform pg_temp.keep(k, 'b', 0, 11);
  -- 8  B's value sits exactly at the ceiling (10 * 10 = 100) on three days; A is ordinary. (0028 removed the ceiling guard: B counts.)
  c := pg_temp.circle(8, array['b']); k := pg_temp.commit(8, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 9); perform pg_temp.keep(k, 'b', 0, 2, 100); perform pg_temp.keep(k, 'b', 3, 9, 15);
  -- 9  created exactly 24 hours before offset 0 began (UTC+14): every day counts. 10  one minute later: offset 0 does not.
  c := pg_temp.circle(9, array['b']); k := pg_temp.commit(9, c, 'parallel', array['a', 'b']);
  update public.group_challenges set created_at = (pg_temp.d(0)::timestamp at time zone 'Etc/GMT-14') - interval '24 hours' where id = k;
  perform pg_temp.keep(k, 'a', 0, 2); perform pg_temp.keep(k, 'b', 0, 2);
  c := pg_temp.circle(10, array['b']); k := pg_temp.commit(10, c, 'parallel', array['a', 'b']);
  update public.group_challenges set created_at = (pg_temp.d(0)::timestamp at time zone 'Etc/GMT-14') - interval '24 hours' + interval '1 minute' where id = k;
  perform pg_temp.keep(k, 'a', 0, 2); perform pg_temp.keep(k, 'b', 0, 2);
  -- 11 everyone in: A, B, C keep the same three days.  12 only A and B do.
  c := pg_temp.circle(11, array['b', 'c']); k := pg_temp.commit(11, c, 'parallel', array['a', 'b', 'c']);
  perform pg_temp.keep(k, 'a', 0, 2); perform pg_temp.keep(k, 'b', 0, 2); perform pg_temp.keep(k, 'c', 0, 2);
  c := pg_temp.circle(12, array['b']); k := pg_temp.commit(12, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 9); perform pg_temp.keep(k, 'b', 0, 9);
  -- 13 together, reached by A and B (three days each).  14 B has two days.  15 A alone.
  c := pg_temp.circle(13, array['b']); k := pg_temp.commit(13, c, 'collective', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 2); perform pg_temp.keep(k, 'b', 0, 2);
  update public.group_challenges set completed_at = now() where id = k;
  c := pg_temp.circle(14, array['b']); k := pg_temp.commit(14, c, 'collective', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 9); perform pg_temp.keep(k, 'b', 0, 1);
  update public.group_challenges set completed_at = now() where id = k;
  c := pg_temp.circle(15, '{}'::text[]); k := pg_temp.commit(15, c, 'collective', array['a']);
  perform pg_temp.keep(k, 'a', 0, 20);
  update public.group_challenges set completed_at = now() where id = k;
  -- 16 a shared rest day (offset 3): six steady days around it.  17 B paused on offset 3, A kept it.
  c := pg_temp.circle(16, array['b']); k := pg_temp.commit(16, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 2); perform pg_temp.keep(k, 'b', 0, 2); perform pg_temp.keep(k, 'a', 4, 6); perform pg_temp.keep(k, 'b', 4, 6);
  insert into public.commitment_rest_days (challenge_id, user_id, day) values (k, pg_temp.uid('a'), pg_temp.d(3)), (k, pg_temp.uid('b'), pg_temp.d(3));
  c := pg_temp.circle(17, array['b']); k := pg_temp.commit(17, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 6); perform pg_temp.keep(k, 'b', 0, 2); perform pg_temp.keep(k, 'b', 4, 6);
  update public.challenge_members set pauses = jsonb_build_array(jsonb_build_object('from', to_char(pg_temp.d(3), 'YYYY-MM-DD'), 'through', to_char(pg_temp.d(3), 'YYYY-MM-DD')))
    where challenge_id = k and user_id = pg_temp.uid('b');
  -- 18 found rhythm: quiet 4..8 (five days), back on 9 and 10.  19 quiet 4..7 (four days), back on 8 and 9.
  c := pg_temp.circle(18, array['b']); k := pg_temp.commit(18, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 3); perform pg_temp.keep(k, 'b', 0, 3); perform pg_temp.keep(k, 'a', 9, 10); perform pg_temp.keep(k, 'b', 9, 10);
  c := pg_temp.circle(19, array['b']); k := pg_temp.commit(19, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 3); perform pg_temp.keep(k, 'b', 0, 3); perform pg_temp.keep(k, 'a', 8, 9); perform pg_temp.keep(k, 'b', 8, 9);
  -- 20 steady month: three people, offsets 0..28 (29 days).  21 two people, 30 days.
  c := pg_temp.circle(20, array['b', 'c']); k := pg_temp.commit(20, c, 'parallel', array['a', 'b', 'c']);
  perform pg_temp.keep(k, 'a', 0, 28); perform pg_temp.keep(k, 'b', 0, 28); perform pg_temp.keep(k, 'c', 0, 28);
  c := pg_temp.circle(21, array['b']); k := pg_temp.commit(21, c, 'parallel', array['a', 'b']);
  perform pg_temp.keep(k, 'a', 0, 29); perform pg_temp.keep(k, 'b', 0, 29);
  -- 23 side by side ended on offset 9: 11 of 20 days kept.  24 12 of 20.
  c := pg_temp.circle(23, array['b']); k := pg_temp.commit(23, c, 'parallel', array['a', 'b'], interval '70 days', 9);
  perform pg_temp.keep(k, 'a', 0, 5); perform pg_temp.keep(k, 'b', 0, 4);
  c := pg_temp.circle(24, array['b']); k := pg_temp.commit(24, c, 'parallel', array['a', 'b'], interval '70 days', 9);
  perform pg_temp.keep(k, 'a', 0, 5); perform pg_temp.keep(k, 'b', 0, 5);
end;
$$;
insert into public.user_blocks (blocker_id, blocked_id) values (pg_temp.uid('a'), pg_temp.uid('d'));

-- Assertions, stage 1 ---------------------------------------------------------------------------------------------------------

set local role authenticated;
select pg_temp.as_user('a');

do $$
declare
  c uuid; n integer;
begin
  -- 1  six steady days: not a week (n-1).
  c := 'f7000000-0000-4000-8000-000000000001';
  select public.evaluate_circle_achievements(c) into n;
  perform pg_temp.expect(n >= 0, 'evaluation of a member is allowed');
  perform pg_temp.expect(not 'circle-steady-week' = any (pg_temp.unlocked(c)), 'six steady days must not unlock a steady week');
  perform pg_temp.expect(pg_temp.progress(c, 'circle-steady-week') = 6, 'progress toward the week should be 6, was ' || coalesce(pg_temp.progress(c, 'circle-steady-week')::text, 'null'));
  perform pg_temp.expect(pg_temp.progress(c, 'circle-days-25') = 12, 'twelve kept member-days of 25');
  -- 2  solo circle: nothing, and the 31st evaluation in an hour is refused.
  c := 'f7000000-0000-4000-8000-000000000002';
  select public.evaluate_circle_achievements(c) into n;
  perform pg_temp.expect(n = 0 and pg_temp.unlocked(c) = '{}', 'a solo circle must unlock nothing');
  for i in 1 .. 29 loop perform public.evaluate_circle_achievements(c); end loop;
  select public.evaluate_circle_achievements(c) into n;
  perform pg_temp.expect(n = -1, 'the 31st evaluation within an hour should be rate limited, got ' || n);
  -- 4  A blocked D: D's days are ignored, so A is alone.
  c := 'f7000000-0000-4000-8000-000000000004';
  select public.evaluate_circle_achievements(c) into n;
  perform pg_temp.expect(n = 0 and pg_temp.unlocked(c) = '{}', 'a blocked member''s contributions must be ignored');
  -- 5  B left on offset 3: days 0..2 are B's, later ones are not. A 10 + B 3 = 13 member-days, and no steady week (run of 3).
  c := 'f7000000-0000-4000-8000-000000000005';
  perform public.evaluate_circle_achievements(c);
  perform pg_temp.expect(pg_temp.progress(c, 'circle-days-25') = 13, 'a leaver''s later days must not count: expected 13, got ' || coalesce(pg_temp.progress(c, 'circle-days-25')::text, 'null'));
  perform pg_temp.expect(not 'circle-steady-week' = any (pg_temp.unlocked(c)), 'a run broken by a departure is not a week');
  -- 6  B was removed on offset 2: two real days, not a real member: the circle has one real member and unlocks nothing.
  c := 'f7000000-0000-4000-8000-000000000006';
  perform public.evaluate_circle_achievements(c);
  perform pg_temp.expect(pg_temp.unlocked(c) = '{}' and coalesce(pg_temp.progress(c, 'circle-days-25'), 0) = 0, 'a member with two real days is not real');
  -- 7  24 member-days (n-1).
  c := 'f7000000-0000-4000-8000-000000000007';
  perform public.evaluate_circle_achievements(c);
  perform pg_temp.expect(not 'circle-days-25' = any (pg_temp.unlocked(c)) and pg_temp.progress(c, 'circle-days-25') = 24, '24 member-days must not unlock 25');
  -- 8  the ceiling (0023 ignored B here; 0028 removed that guard, an honest over-achiever is a real member): A and B both
  --    kept ten days, so the circle holds a steady week and 20 kept member-days.
  c := 'f7000000-0000-4000-8000-000000000008';
  perform public.evaluate_circle_achievements(c);
  perform pg_temp.expect('circle-steady-week' = any (pg_temp.unlocked(c)), 'a member at the ceiling on three days must still count (evidence never discounts progress)');
  perform pg_temp.expect(pg_temp.progress(c, 'circle-days-25') = 20, 'both members'' ten days count: expected 20, got ' || coalesce(pg_temp.progress(c, 'circle-days-25')::text, 'null'));
  -- 9  created exactly 24h before offset 0 began (UTC+14): offsets 0, 1, 2 all count: 6 member-days. 10: offset 0 excluded.
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000009');
  perform pg_temp.expect(pg_temp.progress('f7000000-0000-4000-8000-000000000009', 'circle-days-25') = 6, 'a day beginning exactly 24h after creation counts');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000010');
  perform pg_temp.expect(coalesce(pg_temp.progress('f7000000-0000-4000-8000-000000000010', 'circle-days-25'), 0) = 0, 'a day one minute short of 24h after creation must not count (two real days are not real)');
  -- 11 everyone in: three members all keep offsets 0..2.  12 two members only.
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000011');
  perform pg_temp.expect('circle-everyone-in' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000011')), 'three members keeping the same day unlock everyone-in');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000012');
  perform pg_temp.expect(not 'circle-everyone-in' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000012')), 'two members never unlock everyone-in');
  -- 13 together reached with two real members: first commitment.  14: B has two days.  15: alone.
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000013');
  perform pg_temp.expect('circle-first-commitment' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000013')), 'a together commitment reached by two real members unlocks the first');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000014');
  perform pg_temp.expect(pg_temp.unlocked('f7000000-0000-4000-8000-000000000014') = '{}', 'a together target reached with only one real member unlocks nothing');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000015');
  perform pg_temp.expect(pg_temp.unlocked('f7000000-0000-4000-8000-000000000015') = '{}', 'a together commitment completed alone unlocks nothing');
  -- 16 six steady days around a shared rest day (n-1).  17 B paused one day, A kept it: neutral, six days.
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000016');
  perform pg_temp.expect(pg_temp.progress('f7000000-0000-4000-8000-000000000016', 'circle-steady-week') = 6, 'rest days are neutral: six steady days');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000017');
  perform pg_temp.expect(pg_temp.progress('f7000000-0000-4000-8000-000000000017', 'circle-steady-week') = 6, 'a pause is neutral: six steady days');
  -- 18 five quiet days then two together: found rhythm.  19 four quiet days: not.
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000018');
  perform pg_temp.expect('circle-found-rhythm' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000018')), 'five quiet days then a return unlocks found-rhythm');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000019');
  perform pg_temp.expect(not 'circle-found-rhythm' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000019')), 'four quiet days is not a gap');
  -- 20 three people, 29 steady days: not a month.  21 two people, 30 steady days: not a month (needs three), but a week.
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000020');
  perform pg_temp.expect(not 'circle-steady-month' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000020')), '29 steady days is not a month');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000021');
  perform pg_temp.expect(not 'circle-steady-month' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000021'))
    and 'circle-steady-week' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000021')), 'two real members: a week yes, a month no');
  -- 23 side by side ended, 11 of 20 days kept (n-1): not complete.  24: 12 of 20 (exactly 60%): complete.
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000023');
  perform pg_temp.expect(not 'circle-first-commitment' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000023')), '55% is not steady');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000024');
  perform pg_temp.expect('circle-first-commitment' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000024')), 'exactly 60% completes a side by side commitment');
end;
$$;

-- Seed, stage 2 (each case one step over its boundary) ------------------------------------------------------------------------
reset role;
do $$
declare k uuid;
begin
  k := 'c7a00000-0000-4000-8000-000000000001'; perform pg_temp.keep(k, 'a', 6, 6); perform pg_temp.keep(k, 'b', 6, 6);       -- seven steady days
  k := 'c7a00000-0000-4000-8000-000000000007'; perform pg_temp.keep(k, 'a', 12, 12);                                         -- 25 member-days
  k := 'c7a00000-0000-4000-8000-000000000020'; perform pg_temp.keep(k, 'a', 29, 29); perform pg_temp.keep(k, 'b', 29, 29); perform pg_temp.keep(k, 'c', 29, 29);  -- thirty
  k := 'c7a00000-0000-4000-8000-000000000016'; perform pg_temp.keep(k, 'a', 7, 7); perform pg_temp.keep(k, 'b', 7, 7);       -- seven around the rest day
  k := 'c7a00000-0000-4000-8000-000000000017'; perform pg_temp.keep(k, 'b', 7, 7); perform pg_temp.keep(k, 'a', 7, 7);       -- seven around the pause
  k := 'c7a00000-0000-4000-8000-000000000014'; perform pg_temp.keep(k, 'b', 2, 2);                                           -- B's third day
end;
$$;
set local role authenticated;
select pg_temp.as_user('b');

do $$
declare
  c uuid; n integer;
begin
  c := 'f7000000-0000-4000-8000-000000000001';
  select public.evaluate_circle_achievements(c) into n;
  perform pg_temp.expect('circle-steady-week' = any (pg_temp.unlocked(c)), 'seven steady days unlock the week (evaluated by the other member)');
  perform pg_temp.expect(n >= 1, 'the evaluation reports the new unlock');
  -- Idempotent: again.
  select public.evaluate_circle_achievements(c) into n;
  perform pg_temp.expect(n = 0, 'evaluating again changes nothing');
  perform pg_temp.expect((select count(*) from public.circle_achievements where circle_id = c and achievement_id = 'circle-steady-week') = 1, 'one unlock per circle and achievement');
  perform pg_temp.expect((select count(*) from public.circle_cosmetics where circle_id = c and reward_id = 'decoration:fireflies') = 1, 'the decoration is granted to the circle once');
  perform pg_temp.expect((select count(*) from public.circle_activity_events where circle_id = c and kind = 'achievement_unlocked' and actor_id is null
                            and achievement_id = 'circle-steady-week') = 1, 'one circle-wide feed event, with no actor');
  perform pg_temp.expect((select evidence ->> 'members' from public.circle_achievements where circle_id = c and achievement_id = 'circle-steady-week') = '2', 'evidence counts the members');
  perform pg_temp.expect((select evidence::text from public.circle_achievements where circle_id = c and achievement_id = 'circle-steady-week') !~ '[0-9a-f]{8}-[0-9a-f]{4}', 'evidence carries no id');
  c := 'f7000000-0000-4000-8000-000000000007';
  perform public.evaluate_circle_achievements(c);
  perform pg_temp.expect('circle-days-25' = any (pg_temp.unlocked(c)), '25 member-days unlock the first rung');
  c := 'f7000000-0000-4000-8000-000000000020';
  perform public.evaluate_circle_achievements(c);
  perform pg_temp.expect('circle-steady-month' = any (pg_temp.unlocked(c)) and exists (select 1 from public.circle_cosmetics where circle_id = c and reward_id = 'decoration:lanterns'), '30 steady days with three people unlock the month and lanterns');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000016');
  perform pg_temp.expect('circle-steady-week' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000016')), 'seven steady days across a shared rest day');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000017');
  perform pg_temp.expect('circle-steady-week' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000017')), 'seven steady days across a pause');
  perform public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000014');
  perform pg_temp.expect('circle-first-commitment' = any (pg_temp.unlocked('f7000000-0000-4000-8000-000000000014')), 'a second real member (three days) completes it');
end;
$$;

-- Access: circle members only, nothing writable ---------------------------------------------------------------------------------
select pg_temp.as_user('d');
do $$
declare n integer;
begin
  select public.evaluate_circle_achievements('f7000000-0000-4000-8000-000000000001') into n;
  perform pg_temp.expect(n is null, 'a non-member cannot evaluate');
  perform pg_temp.expect((select count(*) from public.circle_achievements where circle_id = 'f7000000-0000-4000-8000-000000000001') = 0, 'a non-member reads no unlocks');
  perform pg_temp.expect((select count(*) from public.circle_achievement_progress where circle_id = 'f7000000-0000-4000-8000-000000000001') = 0, 'a non-member reads no progress');
  perform pg_temp.expect((select count(*) from public.circle_cosmetics where circle_id = 'f7000000-0000-4000-8000-000000000001') = 0, 'a non-member reads no decorations');
  perform pg_temp.expect(public.circle_achievement_overview('f7000000-0000-4000-8000-000000000001') = '[]'::jsonb, 'a non-member gets an empty overview');
  perform pg_temp.expect(not public.apply_circle_decoration('f7000000-0000-4000-8000-000000000001', 'decoration:fireflies'), 'a non-member cannot apply a decoration');
end;
$$;

select pg_temp.as_user('a');
do $$
declare c uuid := 'f7000000-0000-4000-8000-000000000001';
begin
  perform pg_temp.expect(jsonb_array_length(public.circle_achievement_overview(c) -> 0 -> 'unlocks') >= 1, 'a member reads the overview');
  begin insert into public.circle_achievements (circle_id, achievement_id, definition_version, evidence) values ('f7000000-0000-4000-8000-000000000002', 'circle-days-25', 1, '{"members":2,"days":1,"version":1}');
    raise exception 'FAIL: a client inserted an unlock';
  exception when insufficient_privilege then null; end;
  begin update public.circle_achievements set evidence = '{}' where circle_id = c; raise exception 'FAIL: a client updated an unlock';
  exception when insufficient_privilege then null; end;
  begin delete from public.circle_achievements where circle_id = c; raise exception 'FAIL: a client deleted an unlock';
  exception when insufficient_privilege then null; end;
  begin insert into public.circle_cosmetics (circle_id, reward_id, achievement_id) values ('f7000000-0000-4000-8000-000000000002', 'decoration:lanterns', 'circle-steady-month');
    raise exception 'FAIL: a client granted a decoration';
  exception when insufficient_privilege then null; end;
  begin insert into public.circle_achievement_progress (circle_id, achievement_id, progress) values (c, 'circle-days-25', 25);
    raise exception 'FAIL: a client wrote progress';
  exception when insufficient_privilege then null; end;

  -- Decorations: only owner/admin, only a decoration the circle owns.
  perform pg_temp.expect(not public.apply_circle_decoration(c, 'decoration:lanterns'), 'a circle cannot apply a decoration it has not earned');
  begin update public.circles set pod_decoration_id = 'lanterns' where id = c; raise exception 'FAIL: the owner set an unowned decoration directly';
  exception when insufficient_privilege then null; end;
  perform pg_temp.expect(public.apply_circle_decoration(c, 'decoration:fireflies'), 'the owner applies an owned decoration');
  perform pg_temp.expect((select pod_decoration_id from public.circles where id = c) = 'fireflies', 'the pod now wears it');
  perform pg_temp.expect(public.apply_circle_decoration(c, 'decoration:confetti'), 'a free decoration is still free');
  perform pg_temp.expect(public.apply_circle_decoration(c, null), 'and none is allowed');
  perform pg_temp.expect(not public.apply_circle_decoration(c, 'fireflies; drop table x'), 'malformed ids are refused');
end;
$$;
select pg_temp.as_user('b');
do $$
begin
  perform pg_temp.expect(not public.apply_circle_decoration('f7000000-0000-4000-8000-000000000001', 'decoration:fireflies'), 'a plain member cannot apply it');
end;
$$;

-- The contribution hook -----------------------------------------------------------------------------------------------------------
reset role;
do $$
declare c uuid; k uuid;
begin
  c := pg_temp.circle(22, array['b']);
  k := pg_temp.commit(22, c, 'parallel', array['a', 'b'], interval '3 days', 40);
  update public.group_challenges set start_day = current_date - 3, end_day = current_date + 20,
    starts_at = (current_date - 3)::timestamp at time zone 'Etc/GMT-14', ends_at = (current_date + 21)::timestamp at time zone 'Etc/GMT+12' where id = k;
end;
$$;
set local role authenticated;
select pg_temp.as_user('a');
do $$
declare k uuid := 'c7a00000-0000-4000-8000-000000000022';
begin
  perform pg_temp.expect(public.record_commitment_contribution(k, current_date - 1, 0, true), 'a contribution is recorded');
  perform pg_temp.expect(public.record_commitment_contribution(k, current_date - 2, 0, true), 'another is recorded');
end;
$$;
reset role;
do $$
begin
  -- The first contribution asked for an evaluation; the second, inside the minute, did not.
  perform pg_temp.expect((select count(*) from public.circle_evaluation_runs where circle_id = 'f7000000-0000-4000-8000-000000000022') = 1, 'the contribution path evaluates the circle, throttled to once a minute');
  perform pg_temp.expect(pg_temp.unlocked('f7000000-0000-4000-8000-000000000022') = '{}', 'a fresh commitment unlocks nothing');
end;
$$;

-- Account deletion keeps the circle's achievements; nothing stored points at a person -----------------------------------------------
do $$
declare before_count integer; after_count integer;
begin
  select count(*) into before_count from public.circle_achievements where circle_id = 'f7000000-0000-4000-8000-000000000001';
  perform pg_temp.expect(before_count >= 1, 'circle 1 has unlocks');
  perform pg_temp.expect(not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name in ('circle_achievements', 'circle_achievement_progress', 'circle_cosmetics', 'circle_achievement_definitions')
      and column_name <> 'min_members' and (column_name like '%user%' or column_name like '%member%' or column_name like '%owner%' or column_name like '%actor%' or column_name like '%creator%')
  ), 'no achievement table has a column that names a person');
  delete from auth.users where id = pg_temp.uid('b');
  select count(*) into after_count from public.circle_achievements where circle_id = 'f7000000-0000-4000-8000-000000000001';
  perform pg_temp.expect(after_count = before_count, 'deleting an account keeps the circle''s achievements');
  perform pg_temp.expect(exists (select 1 from public.circle_cosmetics where circle_id = 'f7000000-0000-4000-8000-000000000001'), 'and its decorations');
  perform pg_temp.expect(exists (select 1 from public.circle_activity_events where circle_id = 'f7000000-0000-4000-8000-000000000001' and kind = 'achievement_unlocked' and actor_id is null), 'and its circle-wide feed event');
end;
$$;

rollback;
