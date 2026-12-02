-- Cross-stream integration (migrations 0015-0025 on one chain). Each stream was written and tested on a chain that
-- lacked the others; this file proves they still agree. Impersonates users with request.jwt.claim.sub and calls the
-- real functions wherever the API allows; only time travel (backdating created_at/joined_at so a commitment's days
-- are old enough to count) and inventory grants that the API cannot make are done as the database owner.
-- Run on a disposable local database only; it rolls back.
begin;

create function pg_temp.expect(ok boolean, what text) returns void language plpgsql as
  $f$ begin if ok is not true then raise exception 'FAIL: %', what; end if; end $f$;
-- 1 R (rich, deletes), 2 A (circle admin, friend), 3 B (member, friend), 4 C (member), 5 X (member, blocked by B),
-- 6 Z (stranger), 7 Q (deleted through auth.users directly), 8 D (second circle owner).
create function pg_temp.u(n int) returns uuid language sql as $f$ select (lpad(to_hex(n), 2, '0') || '1a1000-0000-4000-8000-000000000a01')::uuid $f$;
create function pg_temp.who(n int) returns void language sql as $f$ select set_config('request.jwt.claim.sub', pg_temp.u(n)::text, true) $f$;
create function pg_temp.g(n int) returns uuid language sql as $f$ select ('91000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid $f$;
create function pg_temp.stored_value(c uuid, u uuid, d date) returns numeric language sql security definer as
  $f$ select value from public.commitment_contributions where challenge_id = c and user_id = u and day = d $f$;

-- The evaluation's internal view (not callable by API roles), read as the owner but for whoever is impersonated.
create function pg_temp.days(circle uuid, who uuid default null) returns bigint language sql security definer as
  $f$ select count(distinct user_id) from init_authorization.circle_member_days(circle) where who is null or user_id = who $f$;

insert into auth.users (id) select pg_temp.u(n) from generate_series(1, 8) n;
insert into public.circles (id, owner_id, name, visibility) values
  ('c1000000-0000-4000-8000-000000000001', pg_temp.u(1), 'Chain circle', 'private'),
  ('c1000000-0000-4000-8000-000000000002', pg_temp.u(8), 'Other circle', 'private');
select pg_temp.who(1);
insert into public.circle_members (circle_id, user_id, role, created_at) values
  ('c1000000-0000-4000-8000-000000000001', pg_temp.u(2), 'admin', now() - interval '5 days'),
  ('c1000000-0000-4000-8000-000000000001', pg_temp.u(3), 'member', now() - interval '4 days'),
  ('c1000000-0000-4000-8000-000000000001', pg_temp.u(4), 'member', now() - interval '3 days'),
  ('c1000000-0000-4000-8000-000000000001', pg_temp.u(5), 'member', now() - interval '2 days');
select pg_temp.who(8);
insert into public.circle_members (circle_id, user_id, role) values ('c1000000-0000-4000-8000-000000000002', pg_temp.u(1), 'member');
select set_config('request.jwt.claim.sub', '', true);
insert into public.friendships (requester_id, recipient_id, accepted_at) values
  (pg_temp.u(1), pg_temp.u(2), now()), (pg_temp.u(1), pg_temp.u(3), now()), (pg_temp.u(2), pg_temp.u(3), now());
insert into public.user_blocks (blocker_id, blocked_id) values (pg_temp.u(3), pg_temp.u(5));

-- R, B and Q own frames; R also a banner (inventory rows come from the grant path, which the API cannot do for
-- growth sources: ADR 0020 records that gap).
insert into public.cosmetic_inventory (user_id, cosmetic_ref, source_type, source_ref, grant_key)
select pg_temp.u(n), r.id, r.source_type, r.source_ref, 'grant:' || r.id || ':' || r.source_type || ':' || r.source_ref
from (values (1, 'profileframe:leaf'), (1, 'profilebanner:meadow'), (3, 'profileframe:leaf'), (7, 'profileframe:leaf')) v(n, rid)
join public.reward_definitions r on r.id = v.rid;
insert into public.reward_grants (user_id, grant_key, cosmetic_ref, source_type, source_ref)
select user_id, grant_key, cosmetic_ref, source_type, source_ref from public.cosmetic_inventory where user_id in (pg_temp.u(1), pg_temp.u(3), pg_temp.u(7));

set local role authenticated;

-- 1. R, B and Q equip what they own; a stranger cannot see it, a friend can, a blocked circle-mate cannot ------------------
select pg_temp.who(1);
select pg_temp.expect(public.set_profile_cosmetics('profileframe:leaf', 'profilebanner:meadow'), 'R equips owned frame and banner');
select pg_temp.who(3);
select pg_temp.expect(public.set_profile_cosmetics('profileframe:leaf', null), 'B equips an owned frame');
select pg_temp.who(7);
select pg_temp.expect(public.set_profile_cosmetics('profileframe:leaf', null), 'Q equips an owned frame');
select pg_temp.who(2);
select pg_temp.expect((select equipped_frame_id from public.public_profiles where id = pg_temp.u(1)) = 'profileframe:leaf', 'a friend sees R''s frame');
select pg_temp.who(6);
select pg_temp.expect((select count(*) from public.public_profiles where id = pg_temp.u(1) and equipped_frame_id is not null) = 0, 'a stranger sees no frame of R');
select pg_temp.who(5);
select pg_temp.expect((select count(*) from public.public_profiles where id = pg_temp.u(3)) = 0, 'X, blocked by B, cannot see B at all');

-- 2. 0016/0019/0021: R creates a together commitment, the circle is invited, members join, everyone contributes for five days ---
select pg_temp.who(1);
select pg_temp.expect(public.create_group_commitment(pg_temp.g(1), 'Walk together', '', 'together', null, '{}', '{other}',
  'c1000000-0000-4000-8000-000000000001', 1000, 'overall', 5, 1, current_date - 8, current_date + 10, 'UTC', 'amount', false, null), 'R creates the commitment');
select pg_temp.expect((select count(*) from public.list_my_commitment_invitations()) = 0, 'the creator is not invited to their own commitment');
select pg_temp.who(5);
select pg_temp.expect((select count(*) from public.list_my_commitment_invitations()) = 1, 'X (blocked with B, not with R) is invited');
select pg_temp.who(2);
select pg_temp.expect((select count(*) from public.list_my_commitment_invitations()) = 1, 'A is invited');

-- A second commitment by A invites R (the invitation R holds when R deletes), and a third that R creates alone.
select pg_temp.who(2);
select pg_temp.expect(public.create_group_commitment(pg_temp.g(2), 'Read together', '', 'sideBySide', null, '{}', '{reading}',
  'c1000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null), 'A creates a second commitment');
select pg_temp.who(1);
select pg_temp.expect((select count(*) from public.list_my_commitment_invitations()) = 1, 'R holds A''s invitation');
select pg_temp.expect(public.create_group_commitment(pg_temp.g(3), 'R alone', '', 'together', null, '{}', '{other}',
  null, 10, 'overall', 1, 1, current_date, current_date + 10, 'UTC', 'amount', false, null), 'R creates a circle-less commitment');

-- Members join G1 (R is in already).
select pg_temp.who(2); select pg_temp.expect(public.join_group_commitment(pg_temp.g(1), 'UTC', 'amount', false, null), 'A joins');
select pg_temp.who(3); select pg_temp.expect(public.join_group_commitment(pg_temp.g(1), 'UTC', 'completion_only', false, null), 'B joins (amount withheld)');
select pg_temp.who(4); select pg_temp.expect(public.join_group_commitment(pg_temp.g(1), 'UTC', 'amount', false, null), 'C joins');
select pg_temp.who(5); select pg_temp.expect(public.join_group_commitment(pg_temp.g(1), 'UTC', 'amount', false, null), 'X joins');
reset role;
-- Time travel: the commitment is 12 days old and everyone joined 11 days ago, so days -7..-3 are over and old enough.
update public.group_challenges set created_at = now() - interval '12 days' where id = pg_temp.g(1);
update public.challenge_members set joined_at = now() - interval '11 days' where challenge_id = pg_temp.g(1);
set local role authenticated;
do $$
declare n int; d int;
begin
  for n in 1..5 loop
    perform pg_temp.who(n);
    for d in 3..7 loop
      perform pg_temp.expect(public.record_commitment_contribution(pg_temp.g(1), current_date - d, 5, true), 'contribution u' || n || ' day -' || d);
    end loop;
  end loop;
end $$;
-- A revision of an earlier day replaces it (still five days, not six rows).
select pg_temp.who(1);
select pg_temp.expect(public.record_commitment_contribution(pg_temp.g(1), current_date - 5, 7, true), 'R revises day -5');
select pg_temp.expect((select count(*) from public.list_commitment_contributions(pg_temp.g(1)) where "userID" = pg_temp.u(1)) = 5, 'a revision does not add a row');
-- The throttled evaluation after a contribution ran as one of them; run an explicit one as A and read the result.
select pg_temp.who(2);
select pg_temp.expect(public.evaluate_circle_achievements('c1000000-0000-4000-8000-000000000001') is not null, 'A evaluates the circle');
reset role;
select pg_temp.expect((select count(*) from public.circle_achievements where circle_id = 'c1000000-0000-4000-8000-000000000001' and achievement_id = 'circle-everyone-in') = 1,
  'everyone-in unlocked from five real contributors');
select pg_temp.expect((select count(*) from public.circle_evaluation_runs where user_id = pg_temp.u(1)) >= 0, 'evaluation runs table readable');

-- Extra richness for R, as the database owner where no API exists: the circle owns a decoration and progress, R has
-- achievements, rewards, a feed event, an encouragement, a goal.
insert into public.circle_achievements (circle_id, achievement_id, definition_version, evidence)
values ('c1000000-0000-4000-8000-000000000001', 'circle-steady-week', 1, '{"members":4,"days":7,"version":1}') on conflict do nothing;
insert into public.circle_cosmetics (circle_id, reward_id, achievement_id)
values ('c1000000-0000-4000-8000-000000000001', 'decoration:fireflies', 'circle-steady-week') on conflict do nothing;
insert into public.circle_evaluation_runs (user_id, circle_id) values (pg_temp.u(1), 'c1000000-0000-4000-8000-000000000001');
select set_config('request.jwt.claim.sub', pg_temp.u(1)::text, true);
set local role authenticated;
select pg_temp.expect(public.apply_circle_decoration('c1000000-0000-4000-8000-000000000001', 'decoration:fireflies'), 'owner R applies the earned decoration');
select pg_temp.expect(public.submit_achievement_unlock('first-circle', 'unlock:first-circle', now(), 'friends', 1) = 'accepted', 'R unlocks first-circle');
select pg_temp.expect(public.claim_reward('accessory:sunglasses', 'grant:accessory:sunglasses:achievement:first-circle') = 'granted', 'R claims the reward');
select pg_temp.expect(public.claim_reward('accessory:sunglasses', 'grant:accessory:sunglasses:achievement:first-circle') = 'already', 'a second claim is a no-op');
reset role;
insert into public.circle_encouragements (circle_id, sender_id, recipient_id, preset) values
  ('c1000000-0000-4000-8000-000000000001', pg_temp.u(1), pg_temp.u(3), 'here'),
  ('c1000000-0000-4000-8000-000000000001', pg_temp.u(3), pg_temp.u(1), 'here'),
  ('c1000000-0000-4000-8000-000000000001', pg_temp.u(3), pg_temp.u(4), 'here');
insert into public.goals (id, owner_id, title, category, metric_kind, target_value, cadence) values
  ('b1000000-0000-4000-8000-000000000001', pg_temp.u(1), 'R goal', 'fitness', 'completion', 1, 'daily'),
  ('b1000000-0000-4000-8000-000000000002', pg_temp.u(3), 'B goal', 'fitness', 'completion', 1, 'daily');

create temp table before_totals as
  select 'circle_achievements' k, count(*)::bigint n from public.circle_achievements where circle_id = 'c1000000-0000-4000-8000-000000000001'
  union all select 'circle_cosmetics', count(*) from public.circle_cosmetics where circle_id = 'c1000000-0000-4000-8000-000000000001'
  union all select 'contrib_others', count(*) from public.commitment_contributions where challenge_id = pg_temp.g(1) and user_id <> pg_temp.u(1)
  union all select 'b_goals', count(*) from public.goals where owner_id = pg_temp.u(3)
  union all select 'b_inventory', count(*) from public.cosmetic_inventory where user_id = pg_temp.u(3)
  union all select 'c_members', count(*) from public.circle_members where circle_id = 'c1000000-0000-4000-8000-000000000001' and user_id <> pg_temp.u(1);

-- 3. (b) The evaluation ignores a blocked member from the blocker's side only ------------------------------------------------
select pg_temp.who(3);
select pg_temp.expect(pg_temp.days('c1000000-0000-4000-8000-000000000001', pg_temp.u(5)) = 0, 'B''s evaluation ignores X (blocked)');
select pg_temp.expect(pg_temp.days('c1000000-0000-4000-8000-000000000001') = 4, 'B sees four real contributors (R, A, B, C)');
select pg_temp.who(4);
select pg_temp.expect(pg_temp.days('c1000000-0000-4000-8000-000000000001', pg_temp.u(5)) > 0, 'C''s evaluation includes X');
select pg_temp.expect(pg_temp.days('c1000000-0000-4000-8000-000000000001') = 5, 'C sees five real contributors');

-- 4. (a) R deletes the account ---------------------------------------------------------------------------------------------------
set local role authenticated;
select pg_temp.who(1);
do $$
begin
  if public.delete_my_account() is not true then raise exception 'FAIL: R was not deleted (a foreign key or trigger blocked it)'; end if;
end $$;
reset role;

do $$
declare
  r uuid := pg_temp.u(1);
  fk record; col record; hits bigint; scanned integer := 0;
begin
  for fk in
    select c.conrelid::regclass::text as tbl, a.attname as col
    from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any (c.conkey)
    where c.contype = 'f' and c.confrelid in ('public.profiles'::regclass, 'auth.users'::regclass)
  loop
    execute format('select count(*) from %s where %I = $1', fk.tbl, fk.col) into hits using r;
    scanned := scanned + 1;
    if hits <> 0 then raise exception 'FAIL FK scan: % rows in %.% still reference R', hits, fk.tbl, fk.col; end if;
  end loop;
  if scanned < 50 then raise exception 'FAIL: FK scan looked at only % columns', scanned; end if;
  for col in
    select c.table_name, c.column_name, c.data_type
    from information_schema.columns c join information_schema.tables t using (table_schema, table_name)
    where c.table_schema = 'public' and t.table_type = 'BASE TABLE' and c.data_type in ('uuid', 'text')
  loop
    if col.data_type = 'uuid' then
      execute format('select count(*) from public.%I where %I = $1', col.table_name, col.column_name) into hits using r;
    else
      execute format('select count(*) from public.%I where %I like $1', col.table_name, col.column_name) into hits using '%' || r::text || '%';
    end if;
    if hits <> 0 then raise exception 'FAIL column scan: % rows in public.%.% mention R', hits, col.table_name, col.column_name; end if;
  end loop;
  if exists (select 1 from auth.users where id = r) then raise exception 'FAIL: auth user survived'; end if;
  if exists (select 1 from auth.refresh_tokens where user_id = r::text) then raise exception 'FAIL: refresh tokens survived'; end if;
  if exists (select 1 from auth.sessions where user_id = r) then raise exception 'FAIL: sessions survived'; end if;
end $$;

-- Other people's data and the circle's own survive; ownership and creator roles were handed over.
select pg_temp.expect((select owner_id from public.circles where id = 'c1000000-0000-4000-8000-000000000001') = pg_temp.u(2), 'the circle passed to the oldest admin A');
select pg_temp.expect((select role from public.circle_members where circle_id = 'c1000000-0000-4000-8000-000000000001' and user_id = pg_temp.u(2)) = 'owner', 'A holds the owner role');
select pg_temp.expect((select creator_id from public.group_challenges where id = pg_temp.g(1)) = pg_temp.u(2), 'G1 creator passed to the new circle owner');
select pg_temp.expect(not exists (select 1 from public.group_challenges where id = pg_temp.g(3)), 'R''s solo commitment was deleted');
select pg_temp.expect(exists (select 1 from public.group_challenges where id = pg_temp.g(2)), 'A''s commitment (R merely invited) survives');
select pg_temp.expect(not exists (select 1 from public.challenge_invitations where invitee_id = pg_temp.u(1) or invited_by = pg_temp.u(1)), 'no invitation names R');
select pg_temp.expect((select count(*) from public.circle_achievements where circle_id = 'c1000000-0000-4000-8000-000000000001') = (select n from before_totals where k = 'circle_achievements'), 'circle achievements remain');
select pg_temp.expect((select count(*) from public.circle_cosmetics where circle_id = 'c1000000-0000-4000-8000-000000000001') = (select n from before_totals where k = 'circle_cosmetics'), 'circle cosmetics remain');
select pg_temp.expect((select pod_decoration_id from public.circles where id = 'c1000000-0000-4000-8000-000000000001') = 'fireflies', 'the circle keeps its decoration');
select pg_temp.expect((select count(*) from public.commitment_contributions where challenge_id = pg_temp.g(1) and user_id <> pg_temp.u(1)) = (select n from before_totals where k = 'contrib_others'), 'others'' contributions intact');
select pg_temp.expect((select count(*) from public.goals where owner_id = pg_temp.u(3)) = (select n from before_totals where k = 'b_goals'), 'B''s goals intact');
select pg_temp.expect((select count(*) from public.cosmetic_inventory where user_id = pg_temp.u(3)) = (select n from before_totals where k = 'b_inventory'), 'B''s inventory intact');
select pg_temp.expect((select count(*) from public.circle_members where circle_id = 'c1000000-0000-4000-8000-000000000001' and user_id <> pg_temp.u(1)) = (select n from before_totals where k = 'c_members'), 'the other members stay');
select pg_temp.expect(not exists (select 1 from public.circles where owner_id = pg_temp.u(1)), 'R owns no circle');
select pg_temp.expect((select equipped_frame_id from public.profiles where id = pg_temp.u(3)) = 'profileframe:leaf', 'B''s equipped frame unaffected by R''s deletion');

-- 5. (b) evaluation after the deletion and the ownership transfer ---------------------------------------------------------------
set local role authenticated;
select pg_temp.who(2);
select pg_temp.expect(public.evaluate_circle_achievements('c1000000-0000-4000-8000-000000000001') is not null, 'the new owner evaluates after the transfer');
select pg_temp.expect(public.apply_circle_decoration('c1000000-0000-4000-8000-000000000001', 'decoration:fireflies'), 'the new owner can apply the circle''s decoration');
select pg_temp.expect(pg_temp.days('c1000000-0000-4000-8000-000000000001') = 4, 'the deleted member no longer counts (A, B, C, X)');
select pg_temp.expect((select jsonb_array_length(unlocks) from jsonb_to_recordset(public.circle_achievement_overview('c1000000-0000-4000-8000-000000000001')) as t(unlocks jsonb)) >= 2, 'unlocks stay visible to members after R left');
select pg_temp.who(6);
select pg_temp.expect(public.evaluate_circle_achievements('c1000000-0000-4000-8000-000000000001') is null, 'a stranger cannot evaluate');
select pg_temp.expect((select count(*) from public.circle_achievements) = 0, 'a stranger cannot read circle achievements');
select pg_temp.who(5);
select pg_temp.expect(public.evaluate_circle_achievements('c1000000-0000-4000-8000-000000000001') is not null, 'X (blocked by B) may still evaluate as a member');

-- 6. (d) 0021's cap and 0019's rules after 0025 ------------------------------------------------------------------------------------
select pg_temp.who(3);
do $$
declare i int; ok boolean;
begin
  for i in 10..14 loop
    ok := public.create_group_commitment(pg_temp.g(i), 'B ' || i, '', 'together', null, '{}', '{other}',
      'c1000000-0000-4000-8000-000000000001', 10, 'overall', 1, 1, current_date, current_date + 5, 'UTC', 'amount', false, null);
    if not ok then raise exception 'FAIL: B could not create commitment %', i; end if;
  end loop;
  if public.create_group_commitment(pg_temp.g(15), 'B 15', '', 'together', null, '{}', '{other}',
      'c1000000-0000-4000-8000-000000000001', 10, 'overall', 1, 1, current_date, current_date + 5, 'UTC', 'amount', false, null) then
    raise exception 'FAIL: the sixth commitment of the day was accepted';
  end if;
  -- A retry of an existing id is not a new one.
  if not public.create_group_commitment(pg_temp.g(10), 'B 10', '', 'together', null, '{}', '{other}',
      'c1000000-0000-4000-8000-000000000001', 10, 'overall', 1, 1, current_date, current_date + 5, 'UTC', 'amount', false, null) then
    raise exception 'FAIL: a retried create was refused';
  end if;
  -- A plain member cannot start a ranking; an admin or owner cannot rank a sleep metric.
  if public.create_group_commitment(pg_temp.g(16), 'Rank', '', 'competitive', 'healthkit.steps', '{}', '{fitness}',
      'c1000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 5, 'UTC', 'amount', true, null) then
    raise exception 'FAIL: a plain member started a ranking';
  end if;
end $$;
select pg_temp.who(2);
do $$
begin
  begin
    perform public.create_group_commitment(pg_temp.g(17), 'Sleep rank', '', 'competitive', 'healthkit.sleep', '{}', '{sleep}',
      'c1000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 5, 'UTC', 'amount', true, null);
    raise exception 'FAIL: ranking a personal-only metric was accepted';
  exception when check_violation then null;
  end;
end $$;
-- 0019: no direct reads or writes of the member and contribution tables; absurd values and non-members refused.
select pg_temp.who(3);
do $$
begin
  begin perform 1 from public.challenge_members limit 1; raise exception 'FAIL: challenge_members readable';
  exception when insufficient_privilege then null; end;
  begin insert into public.commitment_contributions (challenge_id, user_id, day, idempotency_key, value) values (pg_temp.g(1), pg_temp.u(3), current_date, 'x', 1);
    raise exception 'FAIL: contributions writable'; exception when insufficient_privilege then null; end;
  -- 0028: a ceiling-busting day is clamped to the ceiling (10 * 5 = 50), never refused and never held against the member.
  -- Day -5 is used so the member's later honest contribution for that day replaces it.
  if not public.record_commitment_contribution(pg_temp.g(1), current_date - 5, 1000000, false) then raise exception 'FAIL: a ceiling-busting day was refused instead of clamped'; end if;
  if pg_temp.stored_value(pg_temp.g(1), pg_temp.u(3), current_date - 5) <> 50 then raise exception 'FAIL: a ceiling-busting day was not clamped to the ceiling'; end if;
  if public.record_commitment_contribution(pg_temp.g(1), current_date + 1, 1, false) then raise exception 'FAIL: a future day was accepted'; end if;
end $$;
select pg_temp.who(6);
select pg_temp.expect(not public.record_commitment_contribution(pg_temp.g(1), current_date - 1, 1, true), 'a non-member cannot contribute');
select pg_temp.expect((select count(*) from public.list_commitment_contributions(pg_temp.g(1))) = 0, 'a stranger reads no contributions');
select pg_temp.expect(public.commitment_total(pg_temp.g(1)) is null, 'a stranger reads no total');
select pg_temp.expect(public.submit_achievement_unlock('challenge-finisher', 'unlock:challenge-finisher', now(), 'friends', 1) = 'rejected', 'a server-eligible unlock cannot be forged');
select pg_temp.expect(public.claim_reward('hat:crown', 'grant:hat:crown:achievement:first-commitment') = 'rejected', 'a reward without its unlock is refused');

-- 7. (c) 0024 equipped cosmetics are cleared when 0018 inventory goes, including by deletion ------------------------------------------
reset role;
delete from public.cosmetic_inventory where user_id = pg_temp.u(3) and cosmetic_ref = 'profileframe:leaf';
select pg_temp.expect((select equipped_frame_id from public.profiles where id = pg_temp.u(3)) is null, 'B''s equipped frame cleared when the inventory row is removed');
-- Q wears a frame and is deleted straight through auth.users (dashboard / admin API path): cascade order must not trip on the clearing trigger.
delete from auth.users where id = pg_temp.u(7);
select pg_temp.expect(not exists (select 1 from public.profiles where id = pg_temp.u(7)) and not exists (select 1 from public.cosmetic_inventory where user_id = pg_temp.u(7)), 'Q and their inventory are gone');
select pg_temp.expect(not exists (select 1 from public.reward_grants where user_id = pg_temp.u(7)), 'Q''s grants are gone');

-- 8. (e) every SECURITY DEFINER function pins search_path and is closed to anon and PUBLIC; every table has RLS ---------------------------
do $$
declare bad text;
begin
  select string_agg(n.nspname || '.' || p.proname, ', ') into bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'init_authorization', 'init_account_deletion') and p.prosecdef
    and not coalesce('search_path=""' = any (p.proconfig), false);
  if bad is not null then raise exception 'FAIL: SECURITY DEFINER without search_path = '''': %', bad; end if;

  select string_agg(n.nspname || '.' || p.proname, ', ') into bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'init_authorization', 'init_account_deletion') and p.prosecdef
    and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('public', p.oid, 'execute'));
  if bad is not null then raise exception 'FAIL: SECURITY DEFINER executable by anon or PUBLIC: %', bad; end if;

  -- Not definer, but listed so the exception is explicit: a trigger function cannot be called directly.
  select string_agg(n.nspname || '.' || p.proname, ', ') into bad
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'init_authorization', 'init_account_deletion') and not p.prosecdef and p.prokind = 'f'
    and has_function_privilege('anon', p.oid, 'execute') and p.prorettype <> 'trigger'::regtype;
  if bad is not null then raise exception 'FAIL: invoker function executable by anon: %', bad; end if;

  select string_agg(c.relname, ', ') into bad
  from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and not c.relrowsecurity;
  if bad is not null then raise exception 'FAIL: public tables without RLS: %', bad; end if;

  select string_agg(c.relname, ', ') into bad
  from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v', 'p', 'm')
    and has_table_privilege('anon', c.oid, 'select,insert,update,delete,truncate,references,trigger');
  if bad is not null then raise exception 'FAIL: anon holds privileges on %', bad; end if;

  if exists (select 1 from pg_constraint c where c.contype = 'f' and c.connamespace = 'public'::regnamespace
             and c.confdeltype in ('r', 'a') and c.confrelid in ('public.profiles'::regclass, 'auth.users'::regclass)
             and c.conrelid not in ('public.circles'::regclass, 'public.group_challenges'::regclass)) then
    raise exception 'FAIL: an unexpected RESTRICT/NO ACTION foreign key to a person (only circles.owner_id and group_challenges.creator_id may restrict)';
  end if;
end $$;

rollback;
\echo 'integration_chain: all checks passed'
