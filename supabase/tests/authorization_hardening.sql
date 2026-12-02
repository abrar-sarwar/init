-- Authorization hardening (migration 0019): one named check per verified finding (H1..L9). Every check
-- records a row in a temp table instead of aborting, so a run on a schema without 0019 lists every flaw.
-- Run on a disposable local database only.
begin;

create temp table chk (name text, ok boolean);
grant all on chk to public;

insert into auth.users (id) values
  ('a9000000-0000-4000-8000-00000000000a'), -- circle owner (A)
  ('b9000000-0000-4000-8000-00000000000b'), -- member, hides their name, shares completion only (B)
  ('c9000000-0000-4000-8000-00000000000c'), -- member, shares amounts (C)
  ('d9000000-0000-4000-8000-00000000000d'), -- not in the circle (D)
  ('e9000000-0000-4000-8000-00000000000e'), -- circle admin (E)
  ('f9000000-0000-4000-8000-00000000000f'), -- member later expelled from the circle (F)
  ('19000000-0000-4000-8000-000000000001'), -- member who pauses then leaves (G)
  ('29000000-0000-4000-8000-000000000002'), -- member who pauses then is removed (H)
  ('39000000-0000-4000-8000-000000000003'); -- member whose account is deleted (J)

insert into public.circles (id, owner_id, name, visibility) values
  ('f9100000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-00000000000a', 'Hardening circle', 'private');
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
insert into public.circle_members (circle_id, user_id, role) values
  ('f9100000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-00000000000b', 'member'),
  ('f9100000-0000-4000-8000-000000000001', 'c9000000-0000-4000-8000-00000000000c', 'member'),
  ('f9100000-0000-4000-8000-000000000001', 'e9000000-0000-4000-8000-00000000000e', 'admin'),
  ('f9100000-0000-4000-8000-000000000001', 'f9000000-0000-4000-8000-00000000000f', 'member'),
  ('f9100000-0000-4000-8000-000000000001', '19000000-0000-4000-8000-000000000001', 'member'),
  ('f9100000-0000-4000-8000-000000000001', '29000000-0000-4000-8000-000000000002', 'member'),
  ('f9100000-0000-4000-8000-000000000001', '39000000-0000-4000-8000-000000000003', 'member');

set local role authenticated;

-- Fixtures: c1 together/steps (target 100), c2 together (target 1000), c3 (daily 10), c4 (admin rules) ---------
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
select public.create_group_commitment('c9100000-0000-4000-8000-000000000001', 'Steps', '', 'together', 'healthkit.steps', '{}', '{fitness}',
  'f9100000-0000-4000-8000-000000000001', 100, 'overall', 10, 1, current_date - 3, current_date + 10, 'UTC', 'amount', false, null);
select public.create_group_commitment('c9100000-0000-4000-8000-000000000002', 'Steps two', '', 'together', 'healthkit.steps', '{}', '{fitness}',
  'f9100000-0000-4000-8000-000000000001', 1000, 'overall', 10, 1, current_date - 3, current_date + 10, 'UTC', 'amount', false, null);
select public.create_group_commitment('c9100000-0000-4000-8000-000000000003', 'Steps three', '', 'together', 'healthkit.steps', '{}', '{fitness}',
  'f9100000-0000-4000-8000-000000000001', 100000, 'overall', 10, 1, current_date - 3, current_date + 10, 'UTC', 'amount', false, null);
select public.create_group_commitment('c9100000-0000-4000-8000-000000000004', 'Steps four', '', 'together', 'healthkit.steps', '{}', '{fitness}',
  'f9100000-0000-4000-8000-000000000001', 100000, 'overall', 10, 1, current_date - 3, current_date + 10, 'UTC', 'amount', false, null);

do $$
declare
  c text;
begin
  -- B (completion only, hides name), C (amount), F (completion only, own zone and target), G, H join c1 and c2.
  for c in select unnest(array['c9100000-0000-4000-8000-000000000001', 'c9100000-0000-4000-8000-000000000002']) loop
    perform set_config('request.jwt.claim.sub', 'b9000000-0000-4000-8000-00000000000b', true);
    perform public.join_group_commitment(c::uuid, 'UTC', 'completion_only', false, null);
    perform set_config('request.jwt.claim.sub', 'c9000000-0000-4000-8000-00000000000c', true);
    perform public.join_group_commitment(c::uuid, 'UTC', 'amount', false, null);
  end loop;
  perform set_config('request.jwt.claim.sub', 'b9000000-0000-4000-8000-00000000000b', true);
  perform public.join_group_commitment('c9100000-0000-4000-8000-000000000003', 'UTC', 'completion_only', false, null);
  perform public.update_commitment_settings('c9100000-0000-4000-8000-000000000001', 'UTC', 'completion_only', false, null, true);
  perform set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-00000000000f', true);
  perform public.join_group_commitment('c9100000-0000-4000-8000-000000000001', 'Asia/Tokyo', 'completion_only', false, 7);
  perform set_config('request.jwt.claim.sub', '19000000-0000-4000-8000-000000000001', true);
  perform public.join_group_commitment('c9100000-0000-4000-8000-000000000001', 'UTC', 'completion_only', false, null);
  perform set_config('request.jwt.claim.sub', '29000000-0000-4000-8000-000000000002', true);
  perform public.join_group_commitment('c9100000-0000-4000-8000-000000000001', 'UTC', 'completion_only', false, null);
  perform set_config('request.jwt.claim.sub', 'e9000000-0000-4000-8000-00000000000e', true);
  perform public.join_group_commitment('c9100000-0000-4000-8000-000000000004', 'UTC', 'amount', false, null);
  -- Amounts: c1 = B 40 + C 10 + F 5 = 55 of 100; c2 = B 40 + C 10 = 50 of 1000.
  perform set_config('request.jwt.claim.sub', 'b9000000-0000-4000-8000-00000000000b', true);
  perform public.record_commitment_contribution('c9100000-0000-4000-8000-000000000001', current_date, 40, false);
  perform public.record_commitment_contribution('c9100000-0000-4000-8000-000000000002', current_date, 40, false);
  perform set_config('request.jwt.claim.sub', 'c9000000-0000-4000-8000-00000000000c', true);
  perform public.record_commitment_contribution('c9100000-0000-4000-8000-000000000001', current_date, 10, false);
  perform public.record_commitment_contribution('c9100000-0000-4000-8000-000000000002', current_date, 10, false);
  perform set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-00000000000f', true);
  perform public.record_commitment_contribution('c9100000-0000-4000-8000-000000000001', current_date, 5, false);
end;
$$;

-- H1: the hidden name's stand-in is random, not a hash anyone can recompute ---------------------------------
select set_config('request.jwt.claim.sub', 'c9000000-0000-4000-8000-00000000000c', true);
do $$
declare ok boolean; alias_p uuid; alias_c uuid;
begin
  select "userID" into alias_p from public.list_commitment_participants('c9100000-0000-4000-8000-000000000001') where "hidesName";
  select distinct "userID" into alias_c from public.list_commitment_contributions('c9100000-0000-4000-8000-000000000001')
    where "userID" not in ('a9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-00000000000c', 'f9000000-0000-4000-8000-00000000000f');
  ok := alias_p is not null and alias_p <> 'b9000000-0000-4000-8000-00000000000b'
    and alias_p <> md5('c9100000-0000-4000-8000-000000000001' || 'b9000000-0000-4000-8000-00000000000b')::uuid
    and alias_p = alias_c;
  insert into chk values ('H1 alias is random and consistent across both lists', coalesce(ok, false));
end;
$$;

-- H2a: standings never hand out real ids and names for a commitment -----------------------------------------
do $$
begin
  insert into chk values ('H2a standings refuse commitments',
    not exists (select 1 from public.group_challenge_standings('c9100000-0000-4000-8000-000000000001')));
end;
$$;

-- H2b: the members table is not readable directly -----------------------------------------------------------
do $$
declare ok boolean := false;
begin
  begin
    perform count(*) from public.challenge_members;
  exception when insufficient_privilege then ok := true;
  end;
  insert into chk values ('H2b no direct select on challenge_members', ok);
end;
$$;

-- M2: an invitee-only circle challenge is not shown to the whole circle ---------------------------------------
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
select public.create_group_challenge('c9100000-0000-4000-8000-0000000000a1', 'Invite only', '', 'collective', '{"x":1}', 50, '{}',
  'f9100000-0000-4000-8000-000000000001', now(), now() + interval '10 days');
select public.invite_to_challenge('c9100000-0000-4000-8000-0000000000a1', array['b9000000-0000-4000-8000-00000000000b'::uuid]);
select set_config('request.jwt.claim.sub', 'c9000000-0000-4000-8000-00000000000c', true);
do $$
begin
  insert into chk values ('M2 legacy invitee-only challenge hidden from other circle members',
    not exists (select 1 from public.list_group_challenges() where id = 'c9100000-0000-4000-8000-0000000000a1'));
end;
$$;

-- L2: with two contributors a viewer cannot subtract their own amount to get the other's ---------------------
do $$
declare t numeric; t1 numeric;
begin
  t := public.commitment_total('c9100000-0000-4000-8000-000000000002');
  insert into chk values ('L2 two contributors, one withholding: no total', t is null);
  t1 := public.commitment_total('c9100000-0000-4000-8000-000000000001');
  insert into chk values ('L2 three contributors: total shown', t1 = 55);
end;
$$;

-- L7: roster details only to the member themself or an admin ---------------------------------------------------
do $$
declare r record;
begin
  select * into r from public.list_commitment_participants('c9100000-0000-4000-8000-000000000001') where "userID" = 'f9000000-0000-4000-8000-00000000000f';
  insert into chk values ('L7 other members do not see zone or personal target', r."individualTarget" is null and r."timeZone" = 'UTC');
end;
$$;
select set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-00000000000f', true);
do $$
declare r record;
begin
  select * into r from public.list_commitment_participants('c9100000-0000-4000-8000-000000000001') where "userID" = 'f9000000-0000-4000-8000-00000000000f';
  insert into chk values ('L7 member still sees their own details', r."individualTarget" = 7 and r."timeZone" = 'Asia/Tokyo');
end;
$$;
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
do $$
declare r record;
begin
  select * into r from public.list_commitment_participants('c9100000-0000-4000-8000-000000000001') where "userID" = 'f9000000-0000-4000-8000-00000000000f';
  insert into chk values ('L7 admin sees member details', r."individualTarget" = 7 and r."timeZone" = 'Asia/Tokyo');
end;
$$;

-- L3: one person's day cannot be many times their own daily target (0028: clamped to the ceiling, no longer refused)
reset role;
create function pg_temp.stored_value(c uuid, u uuid, d date) returns numeric language sql security definer as
  $f$ select value from public.commitment_contributions where challenge_id = c and user_id = u and day = d $f$;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b9000000-0000-4000-8000-00000000000b', true);
do $$
declare clamped boolean; exact boolean;
begin
  clamped := public.record_commitment_contribution('c9100000-0000-4000-8000-000000000003', current_date - 1, 101, false)
    and pg_temp.stored_value('c9100000-0000-4000-8000-000000000003', 'b9000000-0000-4000-8000-00000000000b', current_date - 1) = 100;
  exact := public.record_commitment_contribution('c9100000-0000-4000-8000-000000000003', current_date - 1, 100, false)
    and pg_temp.stored_value('c9100000-0000-4000-8000-000000000003', 'b9000000-0000-4000-8000-00000000000b', current_date - 1) = 100;
  insert into chk values ('L3 day value above ten times the daily target is clamped to it (stored 100), not refused', clamped and exact);
end;
$$;

-- L1: pause spans are closed on leaving and on removal ----------------------------------------------------------
select set_config('request.jwt.claim.sub', '19000000-0000-4000-8000-000000000001', true);
select public.set_commitment_paused('c9100000-0000-4000-8000-000000000001', true);
select public.leave_group_challenge('c9100000-0000-4000-8000-000000000001');
select set_config('request.jwt.claim.sub', '29000000-0000-4000-8000-000000000002', true);
select public.set_commitment_paused('c9100000-0000-4000-8000-000000000001', true);
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
select public.remove_commitment_member('c9100000-0000-4000-8000-000000000001', '29000000-0000-4000-8000-000000000002');
reset role;
do $$
begin
  insert into chk values ('L1 no open pause span after leaving',
    not exists (select 1 from public.challenge_members m, jsonb_array_elements(m.pauses) e
                where m.challenge_id = 'c9100000-0000-4000-8000-000000000001' and m.user_id = '19000000-0000-4000-8000-000000000001' and e ->> 'through' is null));
  insert into chk values ('L1 no open pause span after removal',
    not exists (select 1 from public.challenge_members m, jsonb_array_elements(m.pauses) e
                where m.challenge_id = 'c9100000-0000-4000-8000-000000000001' and m.user_id = '29000000-0000-4000-8000-000000000002' and e ->> 'through' is null));
end;
$$;
set local role authenticated;

-- M3: removed and expelled people lose sight of totals and rosters ----------------------------------------------
select set_config('request.jwt.claim.sub', '29000000-0000-4000-8000-000000000002', true);
do $$
begin
  insert into chk values ('M3 member removed from a commitment sees no total', public.commitment_total('c9100000-0000-4000-8000-000000000001') is null);
end;
$$;
reset role;
delete from public.circle_members where circle_id = 'f9100000-0000-4000-8000-000000000001' and user_id = 'f9000000-0000-4000-8000-00000000000f';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-00000000000f', true);
do $$
begin
  insert into chk values ('M3 expelled circle member sees no total', public.commitment_total('c9100000-0000-4000-8000-000000000001') is null);
  insert into chk values ('M3 expelled circle member sees no roster', not exists (select 1 from public.list_commitment_participants('c9100000-0000-4000-8000-000000000001')));
  insert into chk values ('M3 expelled circle member sees no amounts', not exists (select 1 from public.list_commitment_contributions('c9100000-0000-4000-8000-000000000001')));
end;
$$;

-- L6: an admin cannot remove the owner ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'e9000000-0000-4000-8000-00000000000e', true);
do $$
begin
  insert into chk values ('L6 admin cannot remove the circle owner', not public.remove_commitment_member('c9100000-0000-4000-8000-000000000004', 'a9000000-0000-4000-8000-00000000000a'));
end;
$$;
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
do $$
begin
  insert into chk values ('L6 owner can remove an admin', public.remove_commitment_member('c9100000-0000-4000-8000-000000000004', 'e9000000-0000-4000-8000-00000000000e'));
end;
$$;

-- M6: a competitive commitment needs a source the server knows is rankable ------------------------------------
do $$
declare refused boolean := false;
begin
  begin
    refused := not public.create_group_commitment('c9100000-0000-4000-8000-0000000000b1', 'Cut', '', 'competitive', null, '{}', '{fitness}',
      'f9100000-0000-4000-8000-000000000001', 0, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'amount', true, null);
  exception when others then refused := true;
  end;
  insert into chk values ('M6 competitive with no metric source refused', refused);
end;
$$;

-- M4: circle-wide events are verified, keys cannot be squatted, publishing is capped ----------------------------
select set_config('request.jwt.claim.sub', 'b9000000-0000-4000-8000-00000000000b', true);
do $$
declare ok boolean;
begin
  ok := not public.publish_circle_activity('c9100000-0000-4000-8000-0000000000c1', 'f9100000-0000-4000-8000-000000000001', 'challenge_completed',
    'k-forged', 'c9100000-0000-4000-8000-000000000001', 'Everyone finished! Click here', null, null, now());
  insert into chk values ('M4 unverified challenge_completed refused', ok);
  ok := not public.publish_circle_activity('c9100000-0000-4000-8000-0000000000c2', 'f9100000-0000-4000-8000-000000000001', 'milestone_reached',
    'k-forged-2', 'c9100000-0000-4000-8000-000000000001', 'x', 100, null, now());
  insert into chk values ('M4 unreached milestone refused', ok);
  ok := public.publish_circle_activity('c9100000-0000-4000-8000-0000000000c3', 'f9100000-0000-4000-8000-000000000001', 'focus_session_completed',
    'k-same', null, 'Focus', null, null, now());
  insert into chk values ('M4 own event published', ok);
end;
$$;
select set_config('request.jwt.claim.sub', 'c9000000-0000-4000-8000-00000000000c', true);
do $$
begin
  insert into chk values ('M4 same key from another member is not squatted',
    public.publish_circle_activity('c9100000-0000-4000-8000-0000000000c4', 'f9100000-0000-4000-8000-000000000001', 'focus_session_completed',
      'k-same', null, 'Focus', null, null, now()));
end;
$$;
select set_config('request.jwt.claim.sub', 'e9000000-0000-4000-8000-00000000000e', true);
do $$
declare n integer := 0; i integer;
begin
  for i in 1..35 loop
    if public.publish_circle_activity(gen_random_uuid(), 'f9100000-0000-4000-8000-000000000001', 'focus_session_completed',
         'cap-' || i, null, 'Focus', null, null, now()) then n := n + 1; end if;
  end loop;
  insert into chk values ('M4 daily publish cap', n <= 30 and n > 0);
end;
$$;

-- L5: reaction and encouragement caps take a per-person lock first ------------------------------------------------
select set_config('request.jwt.claim.sub', 'c9000000-0000-4000-8000-00000000000c', true);
do $$
declare ev uuid;
begin
  select e.id into ev from public.circle_activity_events e where e.idempotency_key = 'k-same' and e.actor_id = 'b9000000-0000-4000-8000-00000000000b';
  perform public.react_to_event(ev, 'cheer', true);
  insert into chk values ('L5 reaction cap holds a per-person advisory lock',
    exists (select 1 from pg_locks where locktype = 'advisory' and pid = pg_backend_pid()
            and objid = (hashtext('c9000000-0000-4000-8000-00000000000c')::bigint & 4294967295)::oid));
end;
$$;
select set_config('request.jwt.claim.sub', 'b9000000-0000-4000-8000-00000000000b', true);
do $$
begin
  perform public.send_encouragement('f9100000-0000-4000-8000-000000000001', 'c9000000-0000-4000-8000-00000000000c', null, 'keep_going');
  insert into chk values ('L5 encouragement cap holds a per-person advisory lock',
    exists (select 1 from pg_locks where locktype = 'advisory' and pid = pg_backend_pid()
            and objid = (hashtext('b9000000-0000-4000-8000-00000000000b')::bigint & 4294967295)::oid));
end;
$$;

-- M4 verified positives: the creator can announce a start; a reached milestone is allowed -----------------------
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
do $$
begin
  insert into chk values ('M4 creator announces the start',
    public.publish_circle_activity('c9100000-0000-4000-8000-0000000000c5', 'f9100000-0000-4000-8000-000000000001', 'challenge_started',
      'ignored', 'c9100000-0000-4000-8000-000000000001', 'whatever', null, null, now()));
  insert into chk values ('M4 reached milestone published',
    public.publish_circle_activity('c9100000-0000-4000-8000-0000000000c6', 'f9100000-0000-4000-8000-000000000001', 'milestone_reached',
      'ignored-2', 'c9100000-0000-4000-8000-000000000001', null, 25, null, now()));
end;
$$;

-- M5: deleting an account leaves no event that names it ----------------------------------------------------------
select set_config('request.jwt.claim.sub', '39000000-0000-4000-8000-000000000003', true);
select public.publish_circle_activity('c9100000-0000-4000-8000-0000000000d1', 'f9100000-0000-4000-8000-000000000001', 'achievement_unlocked',
  'ach|39000000-0000-4000-8000-000000000003|day-one', null, 'Day One', null, 'day-one', now());
reset role;
delete from public.profiles where id = '39000000-0000-4000-8000-000000000003';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'c9000000-0000-4000-8000-00000000000c', true);
do $$
begin
  insert into chk values ('M5 no event keeps the deleted account''s id',
    not exists (select 1 from public.circle_activity_events where idempotency_key like '%39000000-0000-4000-8000-000000000003%'));
end;
$$;

-- M1: reward forgery and achievement windows -----------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'd9000000-0000-4000-8000-00000000000d', true);
do $$
declare made boolean; r text; r2 text;
begin
  -- Backdated one-person challenge with a target of 1.
  made := public.create_group_challenge('c9100000-0000-4000-8000-0000000000e1', 'Forge', '', 'collective', '{"x":1}', 1, '{}', null,
    now() - interval '10 days', now() - interval '1 day');
  perform public.record_challenge_contribution('c9100000-0000-4000-8000-0000000000e1', gen_random_uuid(), 5, now() - interval '5 days');
  r := public.submit_achievement_unlock('pod-power', 'unlock:pod-power', now(), 'private', 1);
  r2 := public.submit_achievement_unlock('challenge-finisher', 'unlock:challenge-finisher', now(), 'private', 1);
  insert into chk values ('M1 backdated solo challenge cannot be created', not made);
  insert into chk values ('M1 forged pod-power rejected', r = 'rejected');
  insert into chk values ('M1 forged challenge-finisher rejected', r2 = 'rejected');
end;
$$;
do $$
declare r text;
begin
  -- A fresh solo challenge that reaches its own target is still not a pod.
  perform public.create_group_challenge('c9100000-0000-4000-8000-0000000000e2', 'Solo', '', 'collective', '{"x":1}', 1, '{}', null,
    now(), now() + interval '5 days');
  perform public.record_challenge_contribution('c9100000-0000-4000-8000-0000000000e2', gen_random_uuid(), 5, now());
  r := public.submit_achievement_unlock('pod-power', 'unlock:pod-power', now(), 'private', 1);
  insert into chk values ('M1 solo target-reached challenge is not pod-power', r = 'rejected');
end;
$$;
-- 0028: a genuine pod is two accounts that each contributed on three distinct days, all of which began at least 24 hours
-- after the challenge was created. The history is built by hand (a challenge can't be backdated through the API).
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
do $$
begin
  perform public.create_group_challenge('c9100000-0000-4000-8000-0000000000e3', 'Pair', '', 'collective', '{"x":1}', 20, '{}', 'f9100000-0000-4000-8000-000000000001',
    now(), now() + interval '5 days');
  perform public.invite_to_challenge('c9100000-0000-4000-8000-0000000000e3', array['b9000000-0000-4000-8000-00000000000b'::uuid]);
  perform set_config('request.jwt.claim.sub', 'b9000000-0000-4000-8000-00000000000b', true);
  perform public.respond_to_challenge('c9100000-0000-4000-8000-0000000000e3', true);
  perform set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
end;
$$;
reset role;
update public.group_challenges set created_at = now() - interval '10 days', starts_at = now() - interval '10 days' where id = 'c9100000-0000-4000-8000-0000000000e3';
insert into public.challenge_contributions (challenge_id, user_id, entry_id, amount, recorded_at)
select 'c9100000-0000-4000-8000-0000000000e3', u, gen_random_uuid(), 10, now() - make_interval(days => d)
from unnest(array['a9000000-0000-4000-8000-00000000000a'::uuid, 'b9000000-0000-4000-8000-00000000000b'::uuid]) as u
cross join generate_series(3, 5) as d;
set local role authenticated;
do $$
declare r text;
begin
  perform set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
  r := public.submit_achievement_unlock('pod-power', 'unlock:pod-power', now(), 'private', 1);
  insert into chk values ('M1 genuine two-member pod still earns pod-power (two contributors, three days each, 24 h lead)', r = 'accepted');
end;
$$;
select set_config('request.jwt.claim.sub', 'c9000000-0000-4000-8000-00000000000c', true);
do $$
declare r text; r2 text; at timestamptz;
begin
  r := public.submit_achievement_unlock('season-summer-2027', 'unlock:season-summer-2027', now(), 'private', 1);
  insert into chk values ('M1 future seasonal window rejected', r = 'rejected');
  r2 := public.submit_achievement_unlock('day-one', 'unlock:day-one', timestamptz '2026-01-05', 'private', 1);
  select "unlockedAt" into at from public.list_my_achievements() where "achievementID" = 'day-one';
  insert into chk values ('M1 in-window unlock accepted and moment clamped into the window',
    r2 = 'accepted' and at >= timestamptz '2026-12-01T00:00:00Z');
end;
$$;

-- L9 is a lost-race detail that a single session cannot produce; the contract test checks the guard is in the body.

reset role;
do $$
declare bad text;
begin
  select string_agg(name, E'\n  ') into bad from chk where not ok;
  if bad is not null then
    raise exception E'authorization_hardening FAILED:\n  %', bad;
  end if;
  raise notice 'authorization_hardening: % checks, all passed', (select count(*) from chk);
end;
$$;

rollback;
\echo 'authorization_hardening: all checks passed'
