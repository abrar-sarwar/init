-- Circle member rewards (migration 0027): a member who really took part in a circle achievement claims its profile
-- frame/banner exactly once; everyone else is refused; only authorised viewers see it; deletion removes it; the
-- personal frame/banner rules of claim_reward hold. Impersonates users with request.jwt.claim.sub.
-- Run on a disposable local database after applying every migration; it rolls back:
--   psql -X -v ON_ERROR_STOP=1 -f supabase/tests/circle_member_rewards.sql
begin;

insert into auth.users (id) values
  ('a8000000-0000-4000-8000-00000000000a'), -- A: owner, real member, claims first
  ('b8000000-0000-4000-8000-00000000000b'), -- B: real member, circle-mate viewer, deletes the account
  ('c8000000-0000-4000-8000-00000000000c'), -- C: member with only two kept days
  ('d8000000-0000-4000-8000-00000000000d'), -- D: stranger, owns solo circles
  ('e8000000-0000-4000-8000-00000000000e'), -- E: real days, then removed from the circle
  ('f8000000-0000-4000-8000-00000000000f'), -- F: accepted friend of A, in no circle
  ('18000000-0000-4000-8000-000000000001'), -- G: real days, but blocked A and B
  ('28000000-0000-4000-8000-000000000002'), -- H: friend of A who blocked A
  ('38000000-0000-4000-8000-000000000003'); -- L: real days, then left the circle

create function pg_temp.expect(ok boolean, what text) returns void language plpgsql as
  $f$ begin if ok is not true then raise exception 'FAIL: %', what; end if; end $f$;
create function pg_temp.uid(c text) returns uuid language sql as
  $f$ select (c || '8000000-0000-4000-8000-00000000000' || c)::uuid $f$;
create function pg_temp.as_user(m text) returns void language sql as
  $f$ select set_config('request.jwt.claim.sub', pg_temp.uid(m)::text, true) $f$;
create function pg_temp.d(off int) returns date language sql as $f$ select current_date - 60 + off $f$;

-- A circle owned by `owner_code` with the given extra members.
create function pg_temp.circle(n int, owner_code text, extra text[]) returns uuid language plpgsql as $f$
declare cid uuid := ('f8000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid; m text;
begin
  insert into public.circles (id, owner_id, name, visibility) values (cid, pg_temp.uid(owner_code), 'Circle ' || n, 'private');
  perform set_config('request.jwt.claim.sub', pg_temp.uid(owner_code)::text, true);
  foreach m in array extra loop
    insert into public.circle_members (circle_id, user_id, role) values (cid, pg_temp.uid(m), 'member');
  end loop;
  return cid;
end $f$;

create function pg_temp.commit(n int, owner_code text, cid uuid, members text[]) returns uuid language plpgsql as $f$
declare id uuid := ('c8a00000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid; m text;
begin
  insert into public.group_challenges (id, creator_id, circle_id, title, kind, measure, target, starts_at, ends_at, created_at,
                                       start_day, end_day, daily_target)
  values (id, pg_temp.uid(owner_code), cid, 'Commitment ' || n, 'parallel', '{"commitment":{}}'::jsonb, 0,
          pg_temp.d(0)::timestamp at time zone 'Etc/GMT-14', (pg_temp.d(89) + 1)::timestamp at time zone 'Etc/GMT+12',
          now() - interval '70 days', pg_temp.d(0), pg_temp.d(89), 10);
  foreach m in array members loop
    insert into public.challenge_members (challenge_id, user_id, joined_at, time_zone, competitive_consent)
    values (id, pg_temp.uid(m), now() - interval '65 days', 'UTC', false);
  end loop;
  return id;
end $f$;

create function pg_temp.keep(cid uuid, m text, from_off int, to_off int) returns void language sql as $f$
  insert into public.commitment_contributions (challenge_id, user_id, day, idempotency_key, value, completed)
  select cid, pg_temp.uid(m), pg_temp.d(o), cid::text || '|' || m || '|' || o, 0, true
  from generate_series(from_off, to_off) as o
  on conflict (challenge_id, user_id, day) do nothing;
$f$;

-- Seed ----------------------------------------------------------------------------------------------------------------------
do $$
declare
  c uuid; k uuid;
begin
  -- Circle 1: A, B, E, G, L keep ten days; C keeps two. A steady week (seven days) is earned.
  c := pg_temp.circle(1, 'a', array['b', 'c', 'e', '3']);
  k := pg_temp.commit(1, 'a', c, array['a', 'b', 'c', 'e', '3']);
  perform pg_temp.keep(k, 'a', 0, 9); perform pg_temp.keep(k, 'b', 0, 9); perform pg_temp.keep(k, 'e', 0, 9);
  perform pg_temp.keep(k, '3', 0, 9); perform pg_temp.keep(k, 'c', 0, 1);
  -- Circle 4: A, B and G keep ten days; G blocked A and B, so for G nobody else took part.
  c := pg_temp.circle(4, 'a', array['b', '1']);
  k := pg_temp.commit(4, 'a', c, array['a', 'b', '1']);
  perform pg_temp.keep(k, 'a', 0, 9); perform pg_temp.keep(k, 'b', 0, 9); perform pg_temp.keep(k, '1', 0, 9);
  -- Circle 2: D alone, sixty days (never unlocks). Circle 3: D alone with an unlock forced in by the table owner.
  c := pg_temp.circle(2, 'd', '{}'::text[]);
  k := pg_temp.commit(2, 'd', c, array['d']);
  perform pg_temp.keep(k, 'd', 0, 59);
  c := pg_temp.circle(3, 'd', '{}'::text[]);
  k := pg_temp.commit(3, 'd', c, array['d']);
  perform pg_temp.keep(k, 'd', 0, 59);
  insert into public.circle_achievements (circle_id, achievement_id, definition_version, evidence)
  values (c, 'circle-steady-week', 1, '{"members": 2, "days": 7, "version": 1}'::jsonb);
  -- An unlocked achievement that gives nothing to wear, forced into circle 1.
  insert into public.circle_achievements (circle_id, achievement_id, definition_version, evidence)
  values ('f8000000-0000-4000-8000-000000000001', 'circle-days-25', 1, '{"members": 2, "days": 25, "version": 1}'::jsonb);

  -- E was removed (circle and commitment rows gone) and L left (circle row gone; L also left the commitment).
  delete from public.circle_members where circle_id = 'f8000000-0000-4000-8000-000000000001' and user_id in (pg_temp.uid('e'), pg_temp.uid('3'));
  delete from public.challenge_members where challenge_id = 'c8a00000-0000-4000-8000-000000000001' and user_id = pg_temp.uid('e');
  update public.challenge_members set state = 'left', left_at = now(), exit_day = pg_temp.d(9)
    where challenge_id = 'c8a00000-0000-4000-8000-000000000001' and user_id = pg_temp.uid('3');
end;
$$;
insert into public.friendships (requester_id, recipient_id, accepted_at) values
  (pg_temp.uid('a'), pg_temp.uid('f'), now()),
  (pg_temp.uid('a'), pg_temp.uid('2'), now());
-- G blocked A and B; H blocked A.
insert into public.user_blocks (blocker_id, blocked_id) values
  (pg_temp.uid('1'), pg_temp.uid('a')), (pg_temp.uid('1'), pg_temp.uid('b')), (pg_temp.uid('2'), pg_temp.uid('a'));
-- A verified pod-power unlock for B, a device-reported one for C, and a health achievement held by A with a test frame.
insert into public.user_achievements (user_id, achievement_id, unlocked_at, definition_version, visibility, idempotency_key, verified) values
  (pg_temp.uid('b'), 'pod-power', now(), 1, 'friends', 'unlock:pod-power', true),
  (pg_temp.uid('c'), 'pod-power', now(), 1, 'friends', 'unlock:pod-power', false),
  (pg_temp.uid('a'), 'gym-regular', now(), 1, 'friends', 'unlock:gym-regular', false);
insert into public.reward_definitions (id, kind, name, rarity, source_type, source_ref) values
  ('profileframe:gymtest', 'profileframe', 'Gym test frame', 'rare', 'achievement', 'gym-regular');

set local role authenticated;

-- 1. Nobody can claim before or without a real unlock -------------------------------------------------------------------------
select pg_temp.as_user('d');
do $$
begin
  perform pg_temp.expect(public.claim_circle_member_reward('f8000000-0000-4000-8000-000000000002', 'circle-steady-week') = 'rejected',
    'a solo creator whose circle never unlocked cannot claim');
  perform pg_temp.expect(public.claim_circle_member_reward('f8000000-0000-4000-8000-000000000003', 'circle-steady-week') = 'rejected',
    'a self-made one-person circle cannot claim, even if an unlock row existed');
  perform pg_temp.expect(public.claim_circle_member_reward('f8000000-0000-4000-8000-000000000001', 'circle-steady-week') = 'rejected',
    'a non-member cannot claim');
  perform pg_temp.expect(public.claim_circle_member_reward(null, 'circle-steady-week') = 'rejected', 'null circle');
  perform pg_temp.expect(public.claim_circle_member_reward('f8000000-0000-4000-8000-000000000001', null) = 'rejected', 'null achievement');
end;
$$;

select pg_temp.as_user('a');
do $$
declare c constant uuid := 'f8000000-0000-4000-8000-000000000001'; n integer;
begin
  -- Before the evaluator has run the circle has not unlocked the achievement.
  perform pg_temp.expect(public.claim_circle_member_reward(c, 'circle-steady-week') = 'rejected', 'an achievement the circle does not have');
  select public.evaluate_circle_achievements(c) into n;
  perform pg_temp.expect(exists (select 1 from public.circle_achievements where circle_id = c and achievement_id = 'circle-steady-week'),
    'the circle earned a steady week');
  perform pg_temp.expect(public.claim_circle_member_reward(c, 'circle-steady-month') = 'rejected', 'the circle does not have a steady month');
  perform pg_temp.expect(public.claim_circle_member_reward(c, 'circle-days-25') = 'rejected', 'an achievement with nothing to wear gives nothing');
  perform pg_temp.expect(public.claim_circle_member_reward(c, 'no-such-achievement') = 'rejected', 'unknown achievement');
end;
$$;

-- 2. A real member claims exactly once ------------------------------------------------------------------------------------------
do $$
declare c constant uuid := 'f8000000-0000-4000-8000-000000000001';
begin
  perform pg_temp.expect(public.claim_circle_member_reward(c, 'circle-steady-week') = 'granted', 'a member with real days claims');
  perform pg_temp.expect(public.claim_circle_member_reward(c, 'circle-steady-week') = 'already', 'the second claim is a no-op');
  perform pg_temp.expect((select count(*) from public.cosmetic_inventory where user_id = auth.uid() and cosmetic_ref = 'profilebanner:steadyweek') = 1,
    'exactly one inventory row');
  perform pg_temp.expect((select count(*) from public.reward_grants where user_id = auth.uid() and cosmetic_ref = 'profilebanner:steadyweek') = 1,
    'exactly one audit row');
  perform pg_temp.expect((select grant_key from public.cosmetic_inventory where user_id = auth.uid() and cosmetic_ref = 'profilebanner:steadyweek')
    = 'grant:profilebanner:steadyweek:achievement:circle-steady-week' and (select verified from public.cosmetic_inventory where user_id = auth.uid()), 'server grant key, verified');
  -- claim_reward cannot be used for a circle reward (the circle achievement is not in the personal catalogue).
  perform pg_temp.expect(public.claim_reward('profileframe:steadymonth', 'grant:profileframe:steadymonth:achievement:circle-steady-month') = 'rejected',
    'claim_reward never grants a circle reward');
  -- Wearing it is accepted by the existing equip function.
  perform pg_temp.expect(public.set_profile_cosmetics(null, 'profilebanner:steadyweek'), 'the earned banner can be worn');
end;
$$;

-- 3. Everyone else is refused -----------------------------------------------------------------------------------------------------
select pg_temp.as_user('b');
do $$ begin
  perform pg_temp.expect(public.claim_circle_member_reward('f8000000-0000-4000-8000-000000000001', 'circle-steady-week') = 'granted', 'a second real member claims too');
end; $$;
select pg_temp.as_user('c');
do $$ begin
  perform pg_temp.expect(public.claim_circle_member_reward('f8000000-0000-4000-8000-000000000001', 'circle-steady-week') = 'rejected',
    'a member with two kept days cannot claim (needs three)');
end; $$;
select pg_temp.as_user('e');
do $$ begin
  perform pg_temp.expect(public.claim_circle_member_reward('f8000000-0000-4000-8000-000000000001', 'circle-steady-week') = 'rejected', 'a removed member cannot claim');
end; $$;
select pg_temp.as_user('3');
do $$ begin
  perform pg_temp.expect(public.claim_circle_member_reward('f8000000-0000-4000-8000-000000000001', 'circle-steady-week') = 'rejected', 'a member who left cannot claim');
end; $$;
select pg_temp.as_user('a');
select public.evaluate_circle_achievements('f8000000-0000-4000-8000-000000000004');
select pg_temp.as_user('1');
do $$ begin
  perform pg_temp.expect(exists (select 1 from public.circle_achievements where circle_id = 'f8000000-0000-4000-8000-000000000004'
    and achievement_id = 'circle-steady-week'), 'circle 4 did unlock a steady week');
  perform pg_temp.expect(public.claim_circle_member_reward('f8000000-0000-4000-8000-000000000004', 'circle-steady-week') = 'rejected',
    'a member who blocked everyone else who took part has no qualifying commitment');
end; $$;
reset role;
select pg_temp.expect((select count(*) from public.cosmetic_inventory where cosmetic_ref = 'profilebanner:steadyweek') = 2, 'only A and B own the banner');
set local role authenticated;

-- 4. Who sees A's banner ----------------------------------------------------------------------------------------------------------
select pg_temp.as_user('b');
select pg_temp.expect(exists (select 1 from public.public_profiles where id = pg_temp.uid('a') and equipped_banner_id = 'profilebanner:steadyweek'),
  'a circle-mate sees the banner');
select pg_temp.as_user('f');
select pg_temp.expect(exists (select 1 from public.public_profiles where id = pg_temp.uid('a') and equipped_banner_id = 'profilebanner:steadyweek'),
  'an accepted friend sees the banner');
select pg_temp.as_user('d');
select pg_temp.expect(exists (select 1 from public.public_profiles where id = pg_temp.uid('a')) and
  not exists (select 1 from public.public_profiles where id = pg_temp.uid('a') and equipped_banner_id is not null), 'a stranger sees the profile but no banner');
select pg_temp.as_user('e');
select pg_temp.expect(not exists (select 1 from public.public_profiles where id = pg_temp.uid('a') and equipped_banner_id is not null),
  'a removed member no longer sees it');
select pg_temp.as_user('2');
select pg_temp.expect(not exists (select 1 from public.public_profiles where id = pg_temp.uid('a')), 'a viewer who blocked the owner sees nothing');
select pg_temp.as_user('1');
select pg_temp.expect(not exists (select 1 from public.public_profiles where id = pg_temp.uid('a')), 'a blocked pair sees nothing');

-- 5. Personal frames and banners: only server-verified achievements ----------------------------------------------------------------------
select pg_temp.as_user('c');
do $$ begin
  perform pg_temp.expect(public.claim_reward('profilebanner:podpower', 'grant:profilebanner:podpower:achievement:pod-power') = 'rejected',
    'a device-reported pod-power unlock never earns a banner others see');
  perform pg_temp.expect(public.claim_reward('profileframe:leaf', 'grant:profileframe:leaf:growth:3') = 'rejected', 'growth is never server-granted');
end; $$;
select pg_temp.as_user('b');
do $$ begin
  perform pg_temp.expect(public.claim_reward('profilebanner:podpower', 'wrong-key') = 'rejected', 'the key must be the server''s');
  perform pg_temp.expect(public.claim_reward('profilebanner:podpower', 'grant:profilebanner:podpower:achievement:pod-power') = 'granted',
    'a server-verified pod-power unlock earns the banner (even though accessory:podpin is its wardrobe reward)');
  perform pg_temp.expect(public.claim_reward('profilebanner:podpower', 'grant:profilebanner:podpower:achievement:pod-power') = 'already', 'idempotent');
  perform pg_temp.expect(public.claim_reward('profileframe:finisher', 'grant:profileframe:finisher:achievement:challenge-finisher') = 'rejected',
    'no challenge-finisher unlock, no frame');
end; $$;
select pg_temp.as_user('a');
do $$ begin
  perform pg_temp.expect(public.claim_reward('profileframe:gymtest', 'grant:profileframe:gymtest:achievement:gym-regular') = 'rejected',
    'a frame from a device-evaluated achievement is never granted by the server');
end; $$;

-- 6. Privileges ----------------------------------------------------------------------------------------------------------------------------
reset role;
do $$ begin
  perform pg_temp.expect(not has_function_privilege('anon', 'public.claim_circle_member_reward(uuid, text)', 'execute'), 'anon cannot execute');
  perform pg_temp.expect(has_function_privilege('authenticated', 'public.claim_circle_member_reward(uuid, text)', 'execute'), 'authenticated can');
  perform pg_temp.expect(not exists (select 1 from information_schema.routine_privileges where routine_name = 'claim_circle_member_reward'
    and grantee = 'PUBLIC'), 'PUBLIC cannot execute');
  perform pg_temp.expect((select prosecdef and array_to_string(proconfig, ',') in ('search_path=""', 'search_path=') from pg_proc where proname = 'claim_circle_member_reward'),
    'security definer with an empty search_path');
end; $$;
set local role anon;
do $$ declare denied boolean := false; begin
  begin perform public.claim_circle_member_reward('f8000000-0000-4000-8000-000000000001', 'circle-steady-week');
  exception when insufficient_privilege then denied := true; end;
  perform pg_temp.expect(denied, 'anon is refused');
end; $$;
reset role;

-- 7. Deleting the account removes the grants ---------------------------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user('b');
select public.delete_my_account();
reset role;
select pg_temp.expect(not exists (select 1 from public.cosmetic_inventory where user_id = pg_temp.uid('b'))
  and not exists (select 1 from public.reward_grants where user_id = pg_temp.uid('b')), 'account deletion removes the inventory and the audit rows');
select pg_temp.expect(exists (select 1 from public.cosmetic_inventory where user_id = pg_temp.uid('a') and cosmetic_ref = 'profilebanner:steadyweek'),
  'other people keep theirs');

rollback;
select 'circle_member_rewards: all checks passed';
