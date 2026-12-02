-- Group commitments and circle activity (migration 0016): modes, sharing classes, consent, expiry,
-- departures, blocks, admin rules, idempotency, feed, reactions, encouragement, preferences, unread.
-- Run on a disposable local database only.
begin;

insert into auth.users (id) values
  ('a6000000-0000-4000-8000-00000000000a'), -- circle owner
  ('b6000000-0000-4000-8000-00000000000b'), -- member
  ('c6000000-0000-4000-8000-00000000000c'), -- member
  ('d6000000-0000-4000-8000-00000000000d'), -- not in the circle
  ('e6000000-0000-4000-8000-00000000000e'); -- circle admin

insert into public.circles (id, owner_id, name, visibility) values
  ('f6000000-0000-4000-8000-000000000001', 'a6000000-0000-4000-8000-00000000000a', 'Commitment circle', 'private');
-- The owner admits members, even when a fixture is seeded by the database runner.
select set_config('request.jwt.claim.sub', 'a6000000-0000-4000-8000-00000000000a', true);
insert into public.circle_members (circle_id, user_id, role) values
  ('f6000000-0000-4000-8000-000000000001', 'b6000000-0000-4000-8000-00000000000b', 'member'),
  ('f6000000-0000-4000-8000-000000000001', 'c6000000-0000-4000-8000-00000000000c', 'member'),
  ('f6000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-00000000000e', 'admin');

-- Tracking source classes match the app's TrackingRegistry (also checked by SupabaseSchemaContractTests).
do $$
begin
  if init_authorization.metric_sharing('healthkit.steps', '{}', '{}') <> 'competitive_eligible' then raise exception 'steps should be rankable'; end if;
  if init_authorization.metric_sharing('healthkit.workouts.running', '{}', '{}') <> 'competitive_eligible' then raise exception 'running workouts should be rankable'; end if;
  if init_authorization.metric_sharing('healthkit.sleep', '{}', '{}') <> 'personal_only' then raise exception 'sleep should be personal'; end if;
  if init_authorization.metric_sharing('healthkit.active-energy', '{}', '{}') <> 'personal_only' then raise exception 'energy should be personal'; end if;
  if init_authorization.metric_sharing('timer.focus', '{}', '{}') <> 'collective_only' then raise exception 'focus time should be collective only'; end if;
  if init_authorization.metric_sharing('healthkit.steps', '{weight_loss}', '{}') <> 'personal_only' then raise exception 'a weight-loss tag should make any metric personal'; end if;
  if init_authorization.metric_sharing('healthkit.steps', '{}', '{sleep}') <> 'personal_only' then raise exception 'a sleep category should be personal'; end if;
  if init_authorization.metric_sharing('healthkit.steps', '{}', '{finance}') <> 'collective_only' then raise exception 'a sensitive category should cap at collective'; end if;
  if init_authorization.metric_sharing('something.unknown', '{}', '{}') <> 'personal_only' then raise exception 'unknown sources should be personal'; end if;
end;
$$;

-- 0019 revoked direct reads of challenge_members, so the checks below read it through a definer helper.
create function pg_temp.cm(c uuid, u uuid) returns public.challenge_members language sql security definer as
  $f$ select * from public.challenge_members where challenge_id = c and user_id = u $f$;

create function pg_temp.server_total(c uuid) returns numeric language sql security definer as
  $f$ select init_authorization.commitment_total_for(c, null, true) $f$;
create function pg_temp.stored_value(c uuid, u uuid, d date) returns numeric language sql security definer as
  $f$ select value from public.commitment_contributions where challenge_id = c and user_id = u and day = d $f$;

set local role authenticated;

-- Creating ---------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'b6000000-0000-4000-8000-00000000000b', true);
do $$
begin
  -- 0021: a plain member may start the gentle modes (group_commitment_invitations.sql), never a ranking.
  if public.create_group_commitment('c6a00000-0000-4000-8000-000000000098', 'Member ranked', '', 'competitive', 'healthkit.steps', '{}', '{fitness}',
      'f6000000-0000-4000-8000-000000000001', 0, 'overall', 10, 1, current_date - 3, current_date + 10, 'UTC', 'amount', true, null) then
    raise exception 'a plain member created a ranking';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'a6000000-0000-4000-8000-00000000000a', true);
do $$
begin
  -- Together on steps, 100 overall.
  if not public.create_group_commitment('c6a00000-0000-4000-8000-000000000001', 'Steps together', '', 'together', 'healthkit.steps', '{}', '{fitness}',
      'f6000000-0000-4000-8000-000000000001', 100, 'overall', 10, 1, current_date - 3, current_date + 10, 'UTC', 'amount', false, null) then
    raise exception 'the owner could not create a together commitment';
  end if;
  -- Re-sending the same id changes nothing and still succeeds for the creator.
  if not public.create_group_commitment('c6a00000-0000-4000-8000-000000000001', 'Steps together', '', 'together', 'healthkit.steps', '{}', '{fitness}',
      'f6000000-0000-4000-8000-000000000001', 100, 'overall', 10, 1, current_date - 3, current_date + 10, 'UTC', 'amount', false, null) then
    raise exception 'a retried create failed';
  end if;
  if (select count(*) from public.group_challenges where id = 'c6a00000-0000-4000-8000-000000000001') <> 1 then raise exception 'a retried create duplicated'; end if;
  -- Personal-only together (sleep): allowed, classed personal.
  if not public.create_group_commitment('c6a00000-0000-4000-8000-000000000002', 'Lights out', '', 'together', 'healthkit.sleep', '{sleep}', '{sleep}',
      'f6000000-0000-4000-8000-000000000001', 5, 'overall', 1, 1, current_date - 3, current_date + 10, 'UTC', 'amount', false, null) then
    raise exception 'a personal-only together commitment was refused';
  end if;
  if (select metric_sharing from public.group_challenges where id = 'c6a00000-0000-4000-8000-000000000002') <> 'personal_only' then
    raise exception 'sleep was not classed personal';
  end if;
  -- Ranking is refused for every sensitive or non-comparable metric, whatever the client says.
  begin
    perform public.create_group_commitment(gen_random_uuid(), 'Sleep race', '', 'competitive', 'healthkit.sleep', '{sleep}', '{sleep}',
      'f6000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 5, 'UTC', 'amount', true, null);
    raise exception 'a ranked sleep commitment was accepted';
  exception when check_violation then null; end;
  begin
    perform public.create_group_commitment(gen_random_uuid(), 'Lose weight', '', 'competitive', 'healthkit.steps', '{weight_loss}', '{fitness}',
      'f6000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 5, 'UTC', 'amount', true, null);
    raise exception 'a ranked weight-loss commitment was accepted';
  exception when check_violation then null; end;
  begin
    perform public.create_group_commitment(gen_random_uuid(), 'Burn most', '', 'competitive', 'healthkit.active-energy', '{calorie_restriction}', '{fitness}',
      'f6000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 5, 'UTC', 'amount', true, null);
    raise exception 'a ranked calorie commitment was accepted';
  exception when check_violation then null; end;
  begin
    perform public.create_group_commitment(gen_random_uuid(), 'Focus race', '', 'competitive', 'timer.focus', '{}', '{education}',
      'f6000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 5, 'UTC', 'amount', true, null);
    raise exception 'a ranked collective-only commitment was accepted';
  exception when check_violation then null; end;
  begin
    perform public.create_group_commitment(gen_random_uuid(), 'Save most', '', 'competitive', null, '{}', '{finance}',
      'f6000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 5, 'UTC', 'amount', true, null);
    raise exception 'a ranked finance commitment was accepted';
  exception when check_violation then null; end;
  -- Competitive steps is fine; consent forces amounts to be shared.
  if not public.create_group_commitment('c6a00000-0000-4000-8000-000000000003', 'Step showdown', '', 'competitive', 'healthkit.steps', '{}', '{fitness}',
      'f6000000-0000-4000-8000-000000000001', 0, 'overall', 5000, 1, current_date - 3, current_date + 10, 'UTC', 'completion_only', true, null) then
    raise exception 'a ranked steps commitment was refused';
  end if;
  if (pg_temp.cm('c6a00000-0000-4000-8000-000000000003', 'a6000000-0000-4000-8000-00000000000a')).sharing_detail <> 'amount' then
    raise exception 'consent to ranking did not imply sharing amounts';
  end if;
  -- Side by side, circle-less (friends) commitments are the creator's to run.
  if not public.create_group_commitment('c6a00000-0000-4000-8000-000000000004', 'Read nightly', '', 'sideBySide', null, '{}', '{reading}',
      'f6000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date - 3, current_date + 10, 'UTC', 'completion_only', false, null) then
    raise exception 'a side-by-side commitment was refused';
  end if;
  -- The mode and metric can't change afterwards, and completion/ending can't be cleared.
  begin
    update public.group_challenges set kind = 'competitive' where id = 'c6a00000-0000-4000-8000-000000000002';
    raise exception 'updated a table the API has no write grant on';
  exception when insufficient_privilege then null; end;
end;
$$;

-- Joining ---------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'd6000000-0000-4000-8000-00000000000d', true);
do $$
begin
  if public.join_group_commitment('c6a00000-0000-4000-8000-000000000001', 'UTC', 'amount', false, null) then
    raise exception 'someone outside the circle joined';
  end if;
  if exists (select from public.list_group_commitments()) then raise exception 'an outsider can list circle commitments'; end if;
  if public.commitment_total('c6a00000-0000-4000-8000-000000000001') is not null then raise exception 'an outsider can read a total'; end if;
  if exists (select from public.list_commitment_participants('c6a00000-0000-4000-8000-000000000001')) then raise exception 'an outsider can list participants'; end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'b6000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if (select count(*) from public.list_group_commitments('f6000000-0000-4000-8000-000000000001')) <> 4 then
    raise exception 'a circle member should see the circle''s four commitments';
  end if;
  if public.join_group_commitment('c6a00000-0000-4000-8000-000000000001', 'Mars/Olympus', 'amount', false, null) then raise exception 'a bad time zone was accepted'; end if;
  if not public.join_group_commitment('c6a00000-0000-4000-8000-000000000001', 'America/New_York', 'completion_only', false, 5) then
    raise exception 'a circle member could not join';
  end if;
  if not public.join_group_commitment('c6a00000-0000-4000-8000-000000000002', 'UTC', 'amount', false, null) then raise exception 'could not join sleep'; end if;
  if (pg_temp.cm('c6a00000-0000-4000-8000-000000000002', 'b6000000-0000-4000-8000-00000000000b')).sharing_detail <> 'completion_only' then
    raise exception 'a personal-only metric accepted shared amounts';
  end if;
  -- Consent only means something in a competitive commitment, and a member who never agreed can't contribute there.
  if not public.join_group_commitment('c6a00000-0000-4000-8000-000000000003', 'UTC', 'completion_only', false, null) then raise exception 'could not join the showdown'; end if;
  if public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000003', current_date, 9000, false) then
    raise exception 'a member who never agreed to ranking contributed to a ranked commitment';
  end if;
  if not public.update_commitment_settings('c6a00000-0000-4000-8000-000000000003', 'UTC', 'completion_only', true, null, false) then raise exception 'could not consent'; end if;
  if not public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000003', (now() at time zone 'UTC')::date, 9000, false) then
    raise exception 'a consenting member could not contribute';
  end if;
end;
$$;

-- Contributions: one per member per day, derived values only, private amounts stay private ----------------------------
do $$
declare
  today date := (now() at time zone 'America/New_York')::date;
begin
  if not public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000001', today - 1, 40, false) then raise exception 'a member could not contribute'; end if;
  -- Sending the same day again replaces it.
  if not public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000001', today - 1, 45, false) then raise exception 'a correction failed'; end if;
  if (select count(*) from public.commitment_contributions where challenge_id = 'c6a00000-0000-4000-8000-000000000001'
        and user_id = 'b6000000-0000-4000-8000-00000000000b') <> 1 then
    raise exception 'a corrected day counted twice';
  end if;
  if (select value from public.commitment_contributions where challenge_id = 'c6a00000-0000-4000-8000-000000000001'
        and user_id = 'b6000000-0000-4000-8000-00000000000b') <> 45 then raise exception 'the correction did not replace the value'; end if;
  -- Not before the commitment began, not after it ends, not in the member's future, not negative or absurd.
  if public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000001', current_date - 30, 10, false) then raise exception 'a day before the start counted'; end if;
  if public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000001', current_date + 5, 10, false) then raise exception 'a future day counted'; end if;
  if public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000001', today, -1, false) then raise exception 'a negative value counted'; end if;
  -- 0028: an absurd value is no longer refused (that disqualified honest over-achievers): it is clamped to ten times the
  -- larger of the commitment's and the member's daily target and counted at that. Checked on the ranked commitment, where
  -- the member consented (a Together one would complete from a clamped day and close for the next test).
  if not public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000003', (now() at time zone 'UTC')::date, 99999999, false) then raise exception 'an absurd value was refused instead of clamped'; end if;
  if pg_temp.stored_value('c6a00000-0000-4000-8000-000000000003', 'b6000000-0000-4000-8000-00000000000b', (now() at time zone 'UTC')::date)
     <> least(10000000, 10 * (select g.daily_target from public.group_challenges g where g.id = 'c6a00000-0000-4000-8000-000000000003')) then
    raise exception 'an absurd value was not clamped to the ceiling';
  end if;
  -- Put the day back to the 9000 the later ranking checks expect (same member and day: a correction replaces).
  perform public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000003', (now() at time zone 'UTC')::date, 9000, false);
  -- A number for a personal-only metric is refused; a tick is fine.
  if public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000002', today, 7.5, true) then raise exception 'hours of sleep were accepted'; end if;
  if not public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000002', today, 0, true) then raise exception 'a done tick was refused'; end if;
  if exists (select from public.commitment_contributions where challenge_id = 'c6a00000-0000-4000-8000-000000000002' and value <> 0) then
    raise exception 'a personal-only contribution carries a number';
  end if;
  -- Tables only show the caller's own rows.
  if exists (select from public.commitment_contributions where user_id <> 'b6000000-0000-4000-8000-00000000000b') then
    raise exception 'a member read someone else''s contributions through the table';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'a6000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if not public.join_group_commitment('c6a00000-0000-4000-8000-000000000001', 'UTC', 'amount', false, null) then raise exception 'owner could not join'; end if;
  if not public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000001', (now() at time zone 'UTC')::date, 30, false) then raise exception 'owner could not contribute'; end if;
  -- Ben shares done-or-not only: his amount is withheld, his day still reads as kept (45 >= his own 5), and the total counts it.
  if exists (select from public.list_commitment_contributions('c6a00000-0000-4000-8000-000000000001')
             where "userID" = 'b6000000-0000-4000-8000-00000000000b' and value <> 0) then
    raise exception 'an amount that was not shared reached another member';
  end if;
  if not exists (select from public.list_commitment_contributions('c6a00000-0000-4000-8000-000000000001')
                 where "userID" = 'b6000000-0000-4000-8000-00000000000b' and completed) then
    raise exception 'a withheld day lost its tick';
  end if;
  if public.commitment_total('c6a00000-0000-4000-8000-000000000001') <> 75 then
    raise exception 'the total should count the withheld amount (got %)', public.commitment_total('c6a00000-0000-4000-8000-000000000001');
  end if;
  -- The sleep commitment's total counts days kept, never hours.
  if public.commitment_total('c6a00000-0000-4000-8000-000000000002') <> 1 then raise exception 'a personal-only total is not a count of kept days'; end if;
  -- A ranked commitment's amounts are visible (that is what consent means), and only consenting members appear.
  if not exists (select from public.list_commitment_contributions('c6a00000-0000-4000-8000-000000000003')
                 where "userID" = 'b6000000-0000-4000-8000-00000000000b' and value = 9000) then
    raise exception 'a consenting member''s amount is not visible in a ranked commitment';
  end if;
end;
$$;

-- Completion is stored once and is final ---------------------------------------------------------------------------
do $$
begin
  if not public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000001', (now() at time zone 'UTC')::date - 1, 60, false) then raise exception 'could not add'; end if;
  if (select completed_at from public.group_challenges where id = 'c6a00000-0000-4000-8000-000000000001') is null then raise exception 'reaching the target did not complete it'; end if;
  if public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000001', (now() at time zone 'UTC')::date - 2, 5, false) then raise exception 'a contribution after completion counted'; end if;
end;
$$;

-- Admin rules, departures, removal -----------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'b6000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if public.remove_commitment_member('c6a00000-0000-4000-8000-000000000003', 'a6000000-0000-4000-8000-00000000000a') then raise exception 'a member removed the owner'; end if;
  if public.end_group_commitment('c6a00000-0000-4000-8000-000000000003') then raise exception 'a member ended a commitment'; end if;
  if public.invite_to_commitment('c6a00000-0000-4000-8000-000000000003', array['c6000000-0000-4000-8000-00000000000c']::uuid[]) <> 0 then
    raise exception 'a member invited people';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'c6000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if not public.join_group_commitment('c6a00000-0000-4000-8000-000000000003', 'UTC', 'amount', true, null) then raise exception 'C could not join'; end if;
  if not public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000003', (now() at time zone 'UTC')::date, 12000, false) then raise exception 'C could not contribute'; end if;
  if not public.leave_group_challenge('c6a00000-0000-4000-8000-000000000003') then raise exception 'C could not leave'; end if;
  if (pg_temp.cm('c6a00000-0000-4000-8000-000000000003', 'c6000000-0000-4000-8000-00000000000c')).state <> 'left' then raise exception 'leaving did not set the state'; end if;
  if public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000003', (now() at time zone 'UTC')::date, 13000, false) then raise exception 'a member who left contributed'; end if;
  -- Rejoining restores them with their past intact.
  if not public.join_group_commitment('c6a00000-0000-4000-8000-000000000003', 'UTC', 'amount', true, null) then raise exception 'C could not come back'; end if;
  if (select value from public.commitment_contributions where challenge_id = 'c6a00000-0000-4000-8000-000000000003'
        and user_id = 'c6000000-0000-4000-8000-00000000000c') <> 12000 then raise exception 'rejoining lost the past'; end if;
  -- Pausing and resuming; a rest day inside the weekly allowance and not past it.
  if not public.set_commitment_paused('c6a00000-0000-4000-8000-000000000003', true) then raise exception 'could not pause'; end if;
  if public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000003', (now() at time zone 'UTC')::date, 1, false) then raise exception 'a paused member contributed'; end if;
  if public.set_commitment_paused('c6a00000-0000-4000-8000-000000000003', true) then raise exception 'paused twice'; end if;
  if not public.set_commitment_paused('c6a00000-0000-4000-8000-000000000003', false) then raise exception 'could not resume'; end if;
  if jsonb_array_length((pg_temp.cm('c6a00000-0000-4000-8000-000000000003', 'c6000000-0000-4000-8000-00000000000c')).pauses) <> 0 then
    raise exception 'resuming the day it was paused should leave no paused day';
  end if;
  if not public.set_commitment_rest_day('c6a00000-0000-4000-8000-000000000003', current_date + 1, true) then raise exception 'could not set a rest day'; end if;
  if public.set_commitment_rest_day('c6a00000-0000-4000-8000-000000000003', current_date - 1, true) then raise exception 'a rest day in the past was set'; end if;
end;
$$;

-- Blocks, asking not to be named --------------------------------------------------------------------------------------
reset role;
insert into public.user_blocks (blocker_id, blocked_id) values ('a6000000-0000-4000-8000-00000000000a', 'c6000000-0000-4000-8000-00000000000c');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a6000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if exists (select from public.list_commitment_participants('c6a00000-0000-4000-8000-000000000003') where "userID" = 'c6000000-0000-4000-8000-00000000000c') then
    raise exception 'a blocked member is visible to the blocker';
  end if;
  if exists (select from public.list_commitment_contributions('c6a00000-0000-4000-8000-000000000003') where "userID" = 'c6000000-0000-4000-8000-00000000000c') then
    raise exception 'a blocked member''s contributions are visible to the blocker';
  end if;
  if public.commitment_total('c6a00000-0000-4000-8000-000000000003') is null then raise exception 'no total'; end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'c6000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if exists (select from public.list_commitment_participants('c6a00000-0000-4000-8000-000000000003') where "userID" = 'a6000000-0000-4000-8000-00000000000a') then
    raise exception 'the blocker is visible to the blocked member';
  end if;
end;
$$;

reset role;
delete from public.user_blocks where blocker_id = 'a6000000-0000-4000-8000-00000000000a';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b6000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if not public.update_commitment_settings('c6a00000-0000-4000-8000-000000000001', 'America/New_York', 'completion_only', false, 5, true) then
    raise exception 'could not ask not to be named';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'a6000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if exists (select from public.list_commitment_participants('c6a00000-0000-4000-8000-000000000001')
             where "userID" = 'b6000000-0000-4000-8000-00000000000b' or "displayName" is not null and "hidesName" and "userID" <> 'a6000000-0000-4000-8000-00000000000a') then
    raise exception 'someone who asked not to be named was identifiable';
  end if;
  if not exists (select from public.list_commitment_participants('c6a00000-0000-4000-8000-000000000001') where "hidesName" and "displayName" is null) then
    raise exception 'the anonymous member is missing from the roster';
  end if;
  if exists (select from public.list_commitment_contributions('c6a00000-0000-4000-8000-000000000001') where "userID" = 'b6000000-0000-4000-8000-00000000000b') then
    raise exception 'the pseudonymous member''s contributions carry their real id';
  end if;
  -- 0019 (L2): the viewer's number is withheld while it could reveal a hidden amount, so the server's own total is checked.
  if pg_temp.server_total('c6a00000-0000-4000-8000-000000000001') <> 135 then raise exception 'their past dropped out of the total'; end if;
end;
$$;

-- Admin actions by circle owner and admin ----------------------------------------------------------------------------------
do $$
begin
  if public.invite_to_commitment('c6a00000-0000-4000-8000-000000000003', array['d6000000-0000-4000-8000-00000000000d']::uuid[]) <> 0 then
    raise exception 'invited someone outside the circle';
  end if;
  if public.invite_to_commitment('c6a00000-0000-4000-8000-000000000003', array['e6000000-0000-4000-8000-00000000000e']::uuid[]) <> 0 then
    -- 0021: everyone in the circle is invited when the commitment is created, so asking again changes nothing.
    raise exception 'inviting a circle member who was already asked changed something';
  end if;
  if not public.remove_commitment_member('c6a00000-0000-4000-8000-000000000003', 'c6000000-0000-4000-8000-00000000000c') then raise exception 'owner could not remove'; end if;
  if public.remove_commitment_member('c6a00000-0000-4000-8000-000000000003', 'c6000000-0000-4000-8000-00000000000c') then raise exception 'removed twice'; end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'c6000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if public.join_group_commitment('c6a00000-0000-4000-8000-000000000003', 'UTC', 'amount', true, null) then raise exception 'a removed member rejoined'; end if;
  if public.respond_to_challenge('c6a00000-0000-4000-8000-000000000003', true) then raise exception 'a removed member accepted their way back'; end if;
  if public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000003', (now() at time zone 'UTC')::date, 1, false) then raise exception 'a removed member contributed'; end if;
  if exists (select from public.list_group_commitments() where id = 'c6a00000-0000-4000-8000-000000000003') then raise exception 'a removed member still lists it'; end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'e6000000-0000-4000-8000-00000000000e', true);
do $$
begin
  -- A circle admin can end a commitment; afterwards nothing is recorded.
  if not public.join_group_commitment('c6a00000-0000-4000-8000-000000000003', 'UTC', 'amount', true, null) then raise exception 'admin could not join'; end if;
  if not public.end_group_commitment('c6a00000-0000-4000-8000-000000000003') then raise exception 'an admin could not end it'; end if;
  if public.record_commitment_contribution('c6a00000-0000-4000-8000-000000000003', (now() at time zone 'UTC')::date, 5, false) then raise exception 'a contribution after the end counted'; end if;
end;
$$;

-- Activity feed ---------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'b6000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if not public.publish_circle_activity('e7000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000001', 'member_joined', 'joined|b', null, null, null, null, now()) then
    raise exception 'a member could not publish about themselves';
  end if;
  if public.publish_circle_activity('e7000000-0000-4000-8000-000000000002', 'f6000000-0000-4000-8000-000000000001', 'member_joined', 'joined|b', null, null, null, null, now()) then
    raise exception 'the same idempotency key published twice';
  end if;
  if public.publish_circle_activity('e7000000-0000-4000-8000-000000000003', 'f6000000-0000-4000-8000-000000000001', 'not_a_kind', 'x', null, null, null, null, now()) then
    raise exception 'an unknown kind was published';
  end if;
  -- The milestone is a circle-wide event: no actor, and only 25/50/75/100.
  if not public.publish_circle_activity('e7000000-0000-4000-8000-000000000004', 'f6000000-0000-4000-8000-000000000001', 'milestone_reached', 'milestone|c1|50', 'c6a00000-0000-4000-8000-000000000001', 'Steps together', 50, null, now()) then
    raise exception 'a milestone was refused';
  end if;
  if (select actor_id from public.circle_activity_events where id = 'e7000000-0000-4000-8000-000000000004') is not null then raise exception 'a circle-wide event has an actor'; end if;
  -- 0019: circle-wide events are verified, so an odd milestone (or one with no commitment) is refused outright.
  if public.publish_circle_activity('e7000000-0000-4000-8000-000000000005', 'f6000000-0000-4000-8000-000000000001', 'milestone_reached', 'milestone|c1|37', null, null, 37, null, now()) then
    raise exception 'an odd milestone was published';
  end if;
  -- Times from the client never run ahead of the server.
  perform public.publish_circle_activity('e7000000-0000-4000-8000-000000000006', 'f6000000-0000-4000-8000-000000000001', 'focus_session_completed', 'focus|1', null, null, null, null, now() + interval '3 days');
  if (select occurred_at from public.circle_activity_events where id = 'e7000000-0000-4000-8000-000000000006') > now() then raise exception 'a future event time was stored'; end if;
  -- Opting out of sharing a kind: it is never published.
  if not public.set_circle_preferences('f6000000-0000-4000-8000-000000000001', 'all', '{}', array['achievement_unlocked']) then raise exception 'could not set preferences'; end if;
  if public.publish_circle_activity('e7000000-0000-4000-8000-000000000007', 'f6000000-0000-4000-8000-000000000001', 'achievement_unlocked', 'ach|1', null, 'First week', null, 'first-week', now()) then
    raise exception 'an opted-out kind was published';
  end if;
  if public.set_circle_preferences('f6000000-0000-4000-8000-000000000001', 'loud', '{}', '{}') then raise exception 'an unknown level was accepted'; end if;
  if public.set_circle_preferences('f6000000-0000-4000-8000-000000000001', 'all', array['nonsense'], '{}') then raise exception 'an unknown kind was accepted'; end if;
  if not public.set_circle_preferences('f6000000-0000-4000-8000-000000000001', 'all', '{}', '{}') then raise exception 'could not reset'; end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'd6000000-0000-4000-8000-00000000000d', true);
do $$
begin
  if public.publish_circle_activity(gen_random_uuid(), 'f6000000-0000-4000-8000-000000000001', 'member_joined', 'joined|d', null, null, null, null, now()) then raise exception 'an outsider published'; end if;
  if exists (select from public.list_circle_activity('f6000000-0000-4000-8000-000000000001')) then raise exception 'an outsider read the feed'; end if;
  if exists (select from public.circle_activity_events) then raise exception 'an outsider read events through the table'; end if;
  if public.send_encouragement('f6000000-0000-4000-8000-000000000001', 'b6000000-0000-4000-8000-00000000000b', null, 'keep_going') then raise exception 'an outsider encouraged a member'; end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'a6000000-0000-4000-8000-00000000000a', true);
do $$
declare
  seen integer;
begin
  select count(*) into seen from public.list_circle_activity('f6000000-0000-4000-8000-000000000001');
  if seen <> 3 then raise exception 'the feed should hold 3 events, held %', seen; end if;
  if (select unread from public.circle_unread_counts() where "circleID" = 'f6000000-0000-4000-8000-000000000001') <> 3 then raise exception 'unread should be 3'; end if;
  -- Reactions: one per kind, a repeat changes nothing, none on your own, off removes it.
  if not public.react_to_event('e7000000-0000-4000-8000-000000000001', 'clap', true) then raise exception 'could not react'; end if;
  if not public.react_to_event('e7000000-0000-4000-8000-000000000001', 'clap', true) then raise exception 'a repeat should be harmless'; end if;
  if (select count(*) from public.circle_event_reactions where event_id = 'e7000000-0000-4000-8000-000000000001' and user_id = 'a6000000-0000-4000-8000-00000000000a') <> 1 then
    raise exception 'a repeat reaction was stored twice';
  end if;
  if public.react_to_event('e7000000-0000-4000-8000-000000000001', 'boo', true) then raise exception 'an unknown reaction was accepted'; end if;
  if (select (reactions ->> 'clap')::integer from public.list_circle_activity('f6000000-0000-4000-8000-000000000001') where id = 'e7000000-0000-4000-8000-000000000001') <> 1 then
    raise exception 'the feed does not count reactions';
  end if;
  if not public.react_to_event('e7000000-0000-4000-8000-000000000001', 'clap', false) then raise exception 'could not take it back'; end if;
  -- Read marks only move forward.
  if not public.mark_circle_read('f6000000-0000-4000-8000-000000000001') then raise exception 'could not mark read'; end if;
  if (select unread from public.circle_unread_counts() where "circleID" = 'f6000000-0000-4000-8000-000000000001') <> 0 then raise exception 'unread did not clear'; end if;
  -- Encouragement: a kind word, one per person per day, not to yourself, not to outsiders.
  if not public.send_encouragement('f6000000-0000-4000-8000-000000000001', 'b6000000-0000-4000-8000-00000000000b', 'c6a00000-0000-4000-8000-000000000001', 'keep_going') then raise exception 'could not encourage'; end if;
  if public.send_encouragement('f6000000-0000-4000-8000-000000000001', 'b6000000-0000-4000-8000-00000000000b', null, 'proud_of_you') then raise exception 'a second encouragement to one person in a day'; end if;
  if public.send_encouragement('f6000000-0000-4000-8000-000000000001', 'a6000000-0000-4000-8000-00000000000a', null, 'keep_going') then raise exception 'encouraged yourself'; end if;
  if public.send_encouragement('f6000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-00000000000d', null, 'keep_going') then raise exception 'encouraged an outsider'; end if;
  if public.send_encouragement('f6000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-00000000000e', null, 'free text') then raise exception 'a free-text preset was accepted'; end if;
end;
$$;

-- The five-a-day encouragement cap and the forty-a-day reaction cap, set up as the owner of the data.
reset role;
insert into public.circle_encouragements (circle_id, sender_id, recipient_id, preset, sent_day)
select 'f6000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-00000000000e', u, 'keep_going', (now() at time zone 'utc')::date
from (values ('a6000000-0000-4000-8000-00000000000a'::uuid), ('b6000000-0000-4000-8000-00000000000b'), ('c6000000-0000-4000-8000-00000000000c')) as t (u);
insert into auth.users (id) values ('16000000-0000-4000-8000-000000000001'), ('26000000-0000-4000-8000-000000000002');
select set_config('request.jwt.claim.sub', 'a6000000-0000-4000-8000-00000000000a', true);
insert into public.circle_members (circle_id, user_id) values
  ('f6000000-0000-4000-8000-000000000001', '16000000-0000-4000-8000-000000000001'),
  ('f6000000-0000-4000-8000-000000000001', '26000000-0000-4000-8000-000000000002');
insert into public.circle_encouragements (circle_id, sender_id, recipient_id, preset, sent_day)
select 'f6000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-00000000000e', u, 'here', (now() at time zone 'utc')::date
from (values ('16000000-0000-4000-8000-000000000001'::uuid), ('26000000-0000-4000-8000-000000000002')) as t (u);
insert into public.circle_activity_events (id, circle_id, kind, actor_id, idempotency_key, occurred_at)
select ('e8000000-0000-4000-8000-0000000000' || lpad(g::text, 2, '0'))::uuid, 'f6000000-0000-4000-8000-000000000001', 'member_joined',
  'b6000000-0000-4000-8000-00000000000b', 'bulk|' || g, now() - interval '1 hour'
from generate_series(1, 9) g;
insert into public.circle_event_reactions (event_id, user_id, kind)
select ('e8000000-0000-4000-8000-0000000000' || lpad(g::text, 2, '0'))::uuid, 'e6000000-0000-4000-8000-00000000000e', k
from generate_series(1, 8) g, unnest(array['cheer', 'heart', 'fire', 'clap', 'strong']) k;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'e6000000-0000-4000-8000-00000000000e', true);
do $$
begin
  if public.send_encouragement('f6000000-0000-4000-8000-000000000001', 'b6000000-0000-4000-8000-00000000000b', null, 'keep_going') then raise exception 'a sixth encouragement in a day was allowed'; end if;
  if public.react_to_event('e8000000-0000-4000-8000-000000000009', 'cheer', true) then raise exception 'the 41st reaction of the day was accepted'; end if;
  if not public.react_to_event('e8000000-0000-4000-8000-000000000001', 'cheer', false) then raise exception 'removing a reaction is always allowed'; end if;
  if not public.react_to_event('e8000000-0000-4000-8000-000000000009', 'cheer', true) then raise exception 'after removing one there was room'; end if;
end;
$$;

-- The direct table rules: nothing can be written without the functions, anonymous sees nothing ---------------------------
select set_config('request.jwt.claim.sub', 'b6000000-0000-4000-8000-00000000000b', true);
do $$
begin
  begin
    insert into public.circle_activity_events (id, circle_id, kind, idempotency_key, occurred_at)
    values (gen_random_uuid(), 'f6000000-0000-4000-8000-000000000001', 'member_joined', 'direct', now());
    raise exception 'wrote an event straight into the table';
  exception when insufficient_privilege then null; end;
  begin
    insert into public.commitment_contributions (challenge_id, user_id, day, idempotency_key, value)
    values ('c6a00000-0000-4000-8000-000000000001', 'b6000000-0000-4000-8000-00000000000b', current_date, 'direct', 1);
    raise exception 'wrote a contribution straight into the table';
  exception when insufficient_privilege then null; end;
  begin
    update public.circle_read_state set last_read_at = now();
    raise exception 'wrote a read mark straight into the table';
  exception when insufficient_privilege then null; end;
end;
$$;

-- Deleting an account: their numbers go; circle-wide events stay, their personal ones leave no trace -------------------
reset role;
delete from auth.users where id = 'b6000000-0000-4000-8000-00000000000b';
do $$
begin
  if exists (select from public.commitment_contributions where user_id = 'b6000000-0000-4000-8000-00000000000b') then raise exception 'contributions survived account deletion'; end if;
  if exists (select from public.challenge_members where user_id = 'b6000000-0000-4000-8000-00000000000b') then raise exception 'participation survived account deletion'; end if;
  if exists (select from public.circle_event_reactions where user_id = 'b6000000-0000-4000-8000-00000000000b') then raise exception 'reactions survived account deletion'; end if;
  if not exists (select from public.circle_activity_events where id = 'e7000000-0000-4000-8000-000000000004' and actor_id is null) then raise exception 'a circle-wide event was lost'; end if;
  if exists (select from public.circle_activity_events where actor_id = 'b6000000-0000-4000-8000-00000000000b') then raise exception 'an event still names a deleted account'; end if;
end;
$$;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a6000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if exists (select from public.list_circle_activity('f6000000-0000-4000-8000-000000000001') where kind = 'member_joined') then
    raise exception 'a deleted account''s personal events are still in the feed';
  end if;
  if not exists (select from public.list_circle_activity('f6000000-0000-4000-8000-000000000001') where kind = 'milestone_reached') then
    raise exception 'a circle-wide event vanished from the feed';
  end if;
end;
$$;

reset role;
set local role anon;
do $$
begin
  begin
    perform public.list_group_commitments();
    raise exception 'the anonymous role can list commitments';
  exception when insufficient_privilege then null; end;
  begin
    perform public.list_circle_activity('f6000000-0000-4000-8000-000000000001');
    raise exception 'the anonymous role can read a feed';
  exception when insufficient_privilege then null; end;
  begin
    perform 1 from public.tracking_source_classes;
    raise exception 'the anonymous role can read source classes';
  exception when insufficient_privilege then null; end;
end;
$$;

reset role;
rollback;
\echo 'group_commitments: all checks passed'
