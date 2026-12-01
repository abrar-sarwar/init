-- 0009_goal_periods.sql
-- Calendar-based commitment periods (InItCore.GoalSchedule, CommitmentCalendar, PeriodCompletion).
-- Additive only. Written against the contract tests; NOT applied to any database, local or hosted.
--
-- 1. goals.cadence gains 'monthly'.
-- 2. goals.schedule: which days a daily goal is on, its last day, reminder times and the time zone
--    its days are counted in. Owner-only like the rest of the goal row's private fields.
-- 3. goal_period_completions: one row per goal and period in which the target was reached.
--    The primary key (goal_id, period_key) IS the duplicate guard: a second device, a retry, an
--    import or a restart writing the same period conflicts instead of adding a second completion.
--    Rows are never updated. Raw progress stays in progress_entries; reward eligibility reads
--    completions and lives elsewhere.
--
-- A yes/no check-off's progress_entries.id is derived from (goal, period) on the client
-- (CommitmentCalendar.checkOffID), so the existing primary key on progress_entries already keeps a
-- period to one check-off however often it is sent.

-- 1. Monthly cadence ------------------------------------------------------------------------------

alter table public.goals drop constraint goals_cadence_check;
alter table public.goals
  add constraint goals_cadence_check check (cadence in ('daily', 'weekly', 'monthly', 'total'));

-- 2. Schedule -------------------------------------------------------------------------------------

alter table public.goals
  add column if not exists schedule jsonb
    constraint goals_schedule_shape check (
      schedule is null
      or (jsonb_typeof(schedule) = 'object' and octet_length(schedule::text) <= 1024)
    );

comment on column public.goals.schedule is
  'InItCore.GoalSchedule as JSON: weekdays, dayInterval, endDate, reminders, timeZoneIdentifier. Null means every day, '
  'ongoing, in the device time zone. Values are clamped by the app on read.';

-- 3. Completion records ---------------------------------------------------------------------------

create table public.goal_period_completions (
  goal_id uuid not null references public.goals (id) on delete cascade,
  owner_id uuid not null references auth.users (id) on delete cascade,
  -- CommitmentPeriod.key: d:YYYY-MM-DD, w:YYYY-MM-DD (first day of the week), m:YYYY-MM, or whole.
  period_key text not null
    constraint goal_period_completions_period_key_format check (
      period_key ~ '^(d:\d{4}-\d{2}-\d{2}|w:\d{4}-\d{2}-\d{2}|m:\d{4}-\d{2}|whole)$'
    ),
  completed_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint goal_period_completions_pkey primary key (goal_id, period_key)
);

comment on table public.goal_period_completions is
  'One row per goal and period whose target was reached. Insert-only; the primary key keeps it to one.';

create index goal_period_completions_owner_idx on public.goal_period_completions (owner_id, completed_at desc);

alter table public.goal_period_completions enable row level security;

revoke all on table public.goal_period_completions from public, anon, authenticated;
-- Written once and never changed: no UPDATE privilege or policy. Rows go with their goal.
grant select, insert on table public.goal_period_completions to authenticated;

create policy "goal_period_completions: owners read own"
  on public.goal_period_completions for select
  to authenticated
  using (owner_id = (select auth.uid()));

-- Only the goal's owner records a completion, only on their own goal, and never in the future.
create policy "goal_period_completions: owners record on own goals"
  on public.goal_period_completions for insert
  to authenticated
  with check (
    owner_id = (select auth.uid())
    and completed_at <= now() + interval '5 minutes'
    and exists (
      select 1 from public.goals g
      where g.id = goal_period_completions.goal_id and g.owner_id = (select auth.uid())
    )
  );
