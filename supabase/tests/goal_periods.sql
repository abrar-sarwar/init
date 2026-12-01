-- Authorization and uniqueness of goal_period_completions (migration 0009).
-- Two accounts. Each step runs as one of them through the `authenticated` role, the way the app's
-- requests do. Run on a disposable local database only.
begin;

insert into auth.users (id) values
  ('a9000000-0000-4000-8000-000000000001'),
  ('b9000000-0000-4000-8000-000000000002');

-- Each account has one goal of its own. Profiles are created by the sign-up trigger.
insert into public.goals (id, owner_id, title, category, metric_kind, metric_unit_label, target_value, cadence)
values
  ('a9100000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-000000000001', 'Go to the gym', 'fitness', 'completion', null, 1, 'daily'),
  ('b9100000-0000-4000-8000-000000000002', 'b9000000-0000-4000-8000-000000000002', 'Read', 'reading', 'count', 'pages', 20, 'monthly');

set local role authenticated;

-- A records a completed day on their own goal, with a schedule and time zone stored on the goal.
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-000000000001', true);
update public.goals
  set schedule = '{"weekdays":[2,4,6],"timeZoneIdentifier":"America/New_York"}'::jsonb
  where id = 'a9100000-0000-4000-8000-000000000001';
insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at)
values ('a9100000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-000000000001', 'd:2026-11-30', '2026-11-30T12:00:00Z');

do $$
begin
  if (select count(*) from public.goal_period_completions) <> 1 then
    raise exception 'The owner should see exactly their one completion';
  end if;
  if (select schedule ->> 'timeZoneIdentifier' from public.goals where id = 'a9100000-0000-4000-8000-000000000001') <> 'America/New_York' then
    raise exception 'The goal schedule did not round-trip';
  end if;
end;
$$;

-- The same period again (a second device, a retry, a re-import) is refused by the primary key.
do $$
begin
  begin
    insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at)
    values ('a9100000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-000000000001', 'd:2026-11-30', '2026-11-30T13:00:00Z');
    raise exception 'A second completion for the same period was accepted';
  exception when unique_violation then
    null;
  end;
  -- The app's write: insert, ignoring a period that is already recorded. Leaves one row, unchanged.
  insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at)
  values ('a9100000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-000000000001', 'd:2026-11-30', '2026-11-30T14:00:00Z')
  on conflict (goal_id, period_key) do nothing;
  if (select completed_at from public.goal_period_completions where period_key = 'd:2026-11-30') <> '2026-11-30T12:00:00Z'::timestamptz then
    raise exception 'The first completion for a period was rewritten';
  end if;
end;
$$;

-- A completion is never rewritten or removed by an API role.
do $$
declare
  changed integer;
begin
  begin
    update public.goal_period_completions set completed_at = now() where period_key = 'd:2026-11-30';
    raise exception 'An update to a completion was allowed';
  exception when insufficient_privilege then
    null;
  end;
  begin
    delete from public.goal_period_completions where period_key = 'd:2026-11-30';
    raise exception 'A delete of a completion was allowed';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

-- Malformed period keys and completions dated in the future are refused.
do $$
begin
  begin
    insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at)
    values ('a9100000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-000000000001', 'day 2', now());
    raise exception 'A malformed period key was accepted';
  exception when check_violation then
    null;
  end;
  begin
    insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at)
    values ('a9100000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-000000000001', 'd:2026-12-02', now() + interval '2 days');
    raise exception 'A completion dated in the future was accepted';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

-- B can neither see A's completion nor record one on A's goal, as themselves or as A.
select set_config('request.jwt.claim.sub', 'b9000000-0000-4000-8000-000000000002', true);
do $$
begin
  if exists (select from public.goal_period_completions) then
    raise exception 'Another account''s completions are visible';
  end if;
  begin
    insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at)
    values ('a9100000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000002', 'd:2026-12-02', now());
    raise exception 'A completion was recorded on someone else''s goal';
  exception when insufficient_privilege then
    null;
  end;
  begin
    insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at)
    values ('a9100000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-000000000001', 'd:2026-12-02', now());
    raise exception 'A completion was recorded while posing as its owner';
  exception when insufficient_privilege then
    null;
  end;
  -- B's own monthly goal works, with a monthly cadence the old schema refused.
  insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at)
  values ('b9100000-0000-4000-8000-000000000002', 'b9000000-0000-4000-8000-000000000002', 'm:2026-11', '2026-11-28T18:00:00Z');
  if (select count(*) from public.goal_period_completions) <> 1 then
    raise exception 'B should see only their own completion';
  end if;
end;
$$;

-- The anonymous role reads nothing.
reset role;
set local role anon;
do $$
begin
  begin
    perform 1 from public.goal_period_completions;
    raise exception 'The anonymous role could read completions';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

reset role;
-- Deleting a goal takes its completions with it.
delete from public.goals where id = 'b9100000-0000-4000-8000-000000000002';
do $$
begin
  if exists (select from public.goal_period_completions where goal_id = 'b9100000-0000-4000-8000-000000000002') then
    raise exception 'Completions outlived their goal';
  end if;
end;
$$;

rollback;
\echo 'goal_periods: all checks passed'
