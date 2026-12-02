-- 0023_circle_achievements.sql
-- Circle achievements (ADR 0023, InItCore.CircleAchievementCatalog / CircleAchievementEvaluator): milestones a CIRCLE earns
-- together. Additive; not applied to any hosted database. (0021 and 0022 are reserved by other work.)
--
-- * The unlock subject is a circle. `circle_achievements` is unique per (circle, achievement): one achievement per circle
--   ever. It stores counts only (member count, day span, version): no user id, no amount, no health value, no name. Nothing
--   in it points at a person, so deleting an account changes nothing in it and there is nothing to anonymise.
-- * Nothing is writable by API roles. The only writer is `init_authorization.run_circle_evaluation`, reached from
--   `evaluate_circle_achievements` (a circle member, rate limited) and, throttled, from `record_commitment_contribution`.
-- * The rules are the Swift evaluator's, in SQL, from commitment_contributions / challenge_members / commitment_rest_days.
--   They are at least as hard to forge as 0019's `submit_achievement_unlock` (two distinct contributors; real windows):
--     - a commitment counts only when at least TWO distinct non-blocked members each kept it on at least THREE distinct days
--       (so a creator who contributes alone, however long, unlocks nothing; "everyone" and the thirty-day run need THREE);
--     - a day counts only when it is over in every time zone (UTC-12) and began at least 24 hours after the commitment was
--       created (a commitment made today cannot be completed today);
--     - a member whose value sat exactly at the per-day ceiling on three or more days has that commitment ignored for them;
--     - blocked people (either direction with the caller) are ignored entirely, left and removed members stop at their exit day,
--       paused and rest days are neutral, never a miss;
--     - a circle decoration is granted to the CIRCLE once (`circle_cosmetics` unique per circle and reward) and only an owner or
--       admin can apply it, only to that circle's own `pod_decoration_id`, and only a decoration the circle owns.
-- * Residual risk (docs/SECURITY.md): two accounts held by one person who both keep days in a circle can unlock the
--   low-rung achievements. The server cannot tell. The cost is real days over weeks and nothing it unlocks is scarce or sold.
--
-- Thresholds (also InItCore.CircleAchievementThresholds): steady day = kept*5 >= expected*3; 3 kept days per real member;
-- 2 real members per commitment; 24 hour creation lead; ceiling on 3 days disqualifies; quiet gap 5 days; return window 3 days.

-- 1. Catalog ---------------------------------------------------------------------------------------------------------

create table public.circle_achievement_definitions (
  id text primary key check (id ~ '^circle-[a-z0-9-]{1,56}$'),
  version integer not null check (version >= 1),
  title text not null check (char_length(btrim(title)) between 1 and 60),
  detail text not null check (char_length(detail) between 1 and 240),
  artwork_id text not null check (artwork_id ~ '^[a-z0-9-]{1,40}$'),
  rarity text not null check (rarity in ('common', 'uncommon', 'rare', 'epic', 'legendary')),
  target integer not null check (target > 0),
  rule text not null check (rule in ('first_commitment_completed', 'everyone_kept_a_day', 'steady_run', 'kept_member_days', 'found_rhythm_again')),
  min_members integer not null check (min_members between 2 and 10),
  -- A pod decoration the circle receives ("decoration:fireflies"), in the same catalog as Milo's rewards.
  reward_id text references public.reward_definitions (id),
  created_at timestamptz not null default now()
);

insert into public.circle_achievement_definitions (id, version, title, detail, artwork_id, rarity, target, rule, min_members, reward_id) values
  ('circle-first-commitment', 1, 'First one together', 'Your circle completed its first commitment together.', 'circle-first', 'common', 1, 'first_commitment_completed', 2, null),
  ('circle-everyone-in', 1, 'Everyone in', 'Everyone in a commitment kept their day, on the same day.', 'circle-all-in', 'uncommon', 1, 'everyone_kept_a_day', 3, null),
  ('circle-steady-week', 1, 'A steady week', 'Your circle kept a steady rhythm for seven days.', 'circle-week', 'uncommon', 7, 'steady_run', 2, 'decoration:fireflies'),
  ('circle-steady-month', 1, 'A steady month', 'Your circle kept a steady rhythm for thirty days.', 'circle-month', 'rare', 30, 'steady_run', 3, 'decoration:lanterns'),
  ('circle-days-25', 1, 'Twenty-five good days', 'Your circle has kept 25 days together, added up across everyone.', 'circle-days-25', 'common', 25, 'kept_member_days', 2, null),
  ('circle-days-100', 1, 'A hundred good days', 'Your circle has kept 100 days together, added up across everyone.', 'circle-days-100', 'uncommon', 100, 'kept_member_days', 2, null),
  ('circle-days-500', 1, 'Five hundred good days', 'Your circle has kept 500 days together, added up across everyone.', 'circle-days-500', 'rare', 500, 'kept_member_days', 2, null),
  ('circle-days-1000', 1, 'A thousand good days', 'Your circle has kept 1,000 days together, added up across everyone.', 'circle-days-1000', 'epic', 1000, 'kept_member_days', 2, null),
  ('circle-found-rhythm', 1, 'Found your rhythm again', 'Your circle came back together and found its rhythm again.', 'circle-rhythm', 'uncommon', 1, 'found_rhythm_again', 2, null);

-- 2. What circles have earned ----------------------------------------------------------------------------------------

create table public.circle_achievements (
  id uuid primary key default gen_random_uuid(),
  circle_id uuid not null references public.circles (id) on delete cascade,
  achievement_id text not null references public.circle_achievement_definitions (id),
  definition_version integer not null check (definition_version >= 1),
  unlocked_at timestamptz not null default now(),
  -- Counts only: {"members": n, "days": n, "version": n}. Never a user id, an amount, a health value or a name.
  evidence jsonb not null check (
    jsonb_typeof(evidence) = 'object'
    and (evidence - 'members' - 'days' - 'version') = '{}'::jsonb
    and jsonb_typeof(evidence -> 'members') = 'number' and jsonb_typeof(evidence -> 'days') = 'number'
    and jsonb_typeof(evidence -> 'version') = 'number'
  ),
  -- "First one together" only: the commitment it was about. A commitment id is not personal data; it lets members who took
  -- part get their own "Growing Together" credit once, through the app's one event door.
  commitment_id uuid references public.group_challenges (id) on delete set null,
  constraint circle_achievements_unique unique (circle_id, achievement_id)
);
create index circle_achievements_by_circle on public.circle_achievements (circle_id, unlocked_at desc);

-- Progress toward the next rung (counts toward a target, never a person).
create table public.circle_achievement_progress (
  circle_id uuid not null references public.circles (id) on delete cascade,
  achievement_id text not null references public.circle_achievement_definitions (id),
  progress integer not null check (progress >= 0),
  updated_at timestamptz not null default now(),
  primary key (circle_id, achievement_id)
);

-- A decoration a circle owns, granted once per circle and reward.
create table public.circle_cosmetics (
  circle_id uuid not null references public.circles (id) on delete cascade,
  reward_id text not null references public.reward_definitions (id),
  achievement_id text not null references public.circle_achievement_definitions (id),
  granted_at timestamptz not null default now(),
  constraint circle_cosmetics_unique unique (circle_id, reward_id)
);

-- Evaluations asked for, so a person cannot hammer the function (30 an hour per person and circle).
create table public.circle_evaluation_runs (
  user_id uuid not null references public.profiles (id) on delete cascade,
  circle_id uuid not null references public.circles (id) on delete cascade,
  ran_at timestamptz not null default clock_timestamp()
);
create index circle_evaluation_runs_recent on public.circle_evaluation_runs (circle_id, user_id, ran_at desc);

alter table public.circle_achievement_definitions enable row level security;
alter table public.circle_achievements enable row level security;
alter table public.circle_achievement_progress enable row level security;
alter table public.circle_cosmetics enable row level security;
alter table public.circle_evaluation_runs enable row level security;

revoke all on table public.circle_achievement_definitions from public, anon, authenticated;
revoke all on table public.circle_achievements from public, anon, authenticated;
revoke all on table public.circle_achievement_progress from public, anon, authenticated;
revoke all on table public.circle_cosmetics from public, anon, authenticated;
revoke all on table public.circle_evaluation_runs from public, anon, authenticated;
grant select on table public.circle_achievement_definitions to authenticated;
grant select on table public.circle_achievements to authenticated;
grant select on table public.circle_achievement_progress to authenticated;
grant select on table public.circle_cosmetics to authenticated;
grant select on table public.circle_evaluation_runs to authenticated;

create policy "circle achievement definitions: catalog is public to members"
  on public.circle_achievement_definitions for select to authenticated using (true);
-- Members only. The rows hold counts and no person, so there is no blocked pair's effect to hide in them.
create policy "circle achievements: circle members" on public.circle_achievements for select to authenticated
  using (public.is_circle_member(circle_id));
create policy "circle achievement progress: circle members" on public.circle_achievement_progress for select to authenticated
  using (public.is_circle_member(circle_id));
create policy "circle cosmetics: circle members" on public.circle_cosmetics for select to authenticated
  using (public.is_circle_member(circle_id));
-- Bookkeeping for the rate limit: a person sees only their own runs, and nothing is writable.
create policy "circle evaluation runs: own rows" on public.circle_evaluation_runs for select to authenticated
  using (user_id = (select auth.uid()));

-- 3. The feed: a circle's own achievement is a circle-wide event, one per circle and achievement -----------------------

drop policy "circle events: members, never blocked actors" on public.circle_activity_events;
create policy "circle events: members, never blocked actors" on public.circle_activity_events for select to authenticated
  using (
    public.is_circle_member(circle_id)
    and (
      (actor_id is null and kind in ('milestone_reached', 'challenge_started', 'challenge_completed'))
      or (actor_id is null and kind = 'achievement_unlocked' and achievement_id like 'circle-%')
      or (actor_id is not null and not init_authorization.is_blocked_with(actor_id))
    )
  );
create unique index circle_activity_events_circle_achievement_key on public.circle_activity_events (circle_id, idempotency_key)
  where kind = 'achievement_unlocked' and actor_id is null;

-- 4. The days, as the rules see them -----------------------------------------------------------------------------------

-- One row per member per countable day of each QUALIFYING commitment of the circle, as the caller sees it (blocked people
-- are left out). kept / expected / real are the Swift evaluator's member-day states: kept (done, or at or over their
-- target, even on a rest day), expected (present, not a rest day, not paused), and `real` (the member kept this
-- commitment on three or more distinct countable days).
create function init_authorization.circle_member_days(circle_ref uuid)
returns table (challenge_id uuid, kind text, start_day date, user_id uuid, day date, kept boolean, expected boolean, is_real boolean)
language sql stable security definer set search_path = ''
as $$
  with bounds as (
    select init_authorization.local_today('Etc/GMT+12') - 1 as closed_through
  ),
  cs as (
    select g.id, g.kind, g.start_day, g.end_day, g.created_at, g.daily_target, g.metric_sharing, g.rest_days_per_week
    from public.group_challenges g
    where g.circle_id = circle_ref and g.start_day is not null
  ),
  mem as (
    select m.challenge_id, m.user_id, m.individual_target, m.pauses, m.exit_day,
           (m.joined_at at time zone case when init_authorization.valid_time_zone(m.time_zone) then m.time_zone else 'UTC' end)::date as joined_day
    from public.challenge_members m
    join cs on cs.id = m.challenge_id
    where m.state in ('joined', 'paused', 'left', 'removed')
      and not init_authorization.is_blocked_with(m.user_id)
  ),
  -- A member at the per-day ceiling on three or more days is ignored for that commitment.
  ceilinged as (
    select x.challenge_id, x.user_id
    from public.commitment_contributions x
    join cs on cs.id = x.challenge_id
    join mem on mem.challenge_id = x.challenge_id and mem.user_id = x.user_id
    where x.value > 0 and x.value >= least(10000000, greatest(cs.daily_target, coalesce(mem.individual_target, 0)) * 10)
    group by x.challenge_id, x.user_id
    having count(*) >= 3
  ),
  rest as (
    select r.challenge_id, r.user_id, r.day
    from (
      select r0.*, row_number() over (partition by r0.challenge_id, r0.user_id, date_trunc('week', r0.day::timestamp) order by r0.day) as rn
      from public.commitment_rest_days r0
      join cs on cs.id = r0.challenge_id
    ) r
    join cs on cs.id = r.challenge_id
    where r.rn <= cs.rest_days_per_week
  ),
  days as (
    select cs.id as challenge_id, cs.kind, cs.start_day, cs.metric_sharing, cs.daily_target,
           mem.user_id, mem.individual_target, mem.pauses, g.d::date as day
    from cs
    join mem on mem.challenge_id = cs.id
    cross join bounds
    cross join lateral generate_series(
      greatest(cs.start_day, mem.joined_day)::timestamp,
      least(cs.end_day, bounds.closed_through, coalesce(mem.exit_day - 1, cs.end_day))::timestamp,
      interval '1 day') as g (d)
    where not exists (select 1 from ceilinged c where c.challenge_id = cs.id and c.user_id = mem.user_id)
      and (g.d::date)::timestamp at time zone 'Etc/GMT-14' >= cs.created_at + interval '24 hours'
  ),
  graded as (
    select d.challenge_id, d.kind, d.start_day, d.user_id, d.day,
      exists (
        select 1 from public.commitment_contributions x
        where x.challenge_id = d.challenge_id and x.user_id = d.user_id and x.day = d.day
          and (x.completed or (d.metric_sharing <> 'personal_only' and x.value >= coalesce(d.individual_target, d.daily_target)))
      ) as kept,
      not (
        exists (select 1 from rest r where r.challenge_id = d.challenge_id and r.user_id = d.user_id and r.day = d.day)
        or exists (
          select 1 from jsonb_array_elements(d.pauses) as p (span)
          where (p.span ->> 'from')::date <= d.day and (p.span ->> 'through' is null or d.day <= (p.span ->> 'through')::date)
        )
      ) as expected
    from days d
  ),
  with_real as (
    select g.*, count(*) filter (where g.kept) over (partition by g.challenge_id, g.user_id) >= 3 as is_real
    from graded g
  ),
  qualifying as (
    select w.challenge_id
    from with_real w
    where w.is_real
    group by w.challenge_id
    having count(distinct w.user_id) >= 2
  )
  select w.challenge_id, w.kind, w.start_day, w.user_id, w.day, w.kept, w.expected, w.is_real
  from with_real w
  where w.challenge_id in (select q.challenge_id from qualifying q);
$$;
revoke execute on function init_authorization.circle_member_days(uuid) from public, anon, authenticated;

-- 5. The evaluation ----------------------------------------------------------------------------------------------------

-- Works out every circle achievement from the circle's own data and records what is newly unlocked. Idempotent: an
-- unlock is unique per circle and achievement, a reward is granted once per circle, and a repeat changes nothing.
-- Returns how many unlocks are new. The caller is whoever `auth.uid()` is; blocked people are relative to them.
create function init_authorization.run_circle_evaluation(circle_ref uuid)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  def public.circle_achievement_definitions;
  closed_through date := init_authorization.local_today('Etc/GMT+12') - 1;
  first_day date;
  run integer := 0;
  best integer := 0;
  reached_7 date;
  reached_30 date;
  total integer := 0;
  reached_total jsonb := '{}'::jsonb;
  quiet integer := 0;
  window_start date;
  rhythm_day date;
  seen_kept boolean := false;
  tally record;
  real_members integer;
  everyone_day date;
  everyone_members integer;
  everyone_span integer;
  first_day_done date;
  first_commitment uuid;
  first_members integer;
  first_span integer;
  unlock_day date;
  unlock_members integer;
  unlock_span integer;
  unlock_commitment uuid;
  progress_value integer;
  fresh integer := 0;
  inserted boolean;
  target_key text;
begin
  create temporary table if not exists pg_temp.circle_eval_days (
    challenge_id uuid, kind text, start_day date, user_id uuid, day date, kept boolean, expected boolean, is_real boolean
  ) on commit drop;
  truncate pg_temp.circle_eval_days;
  insert into pg_temp.circle_eval_days select * from init_authorization.circle_member_days(circle_ref);

  select count(distinct d.user_id) into real_members from pg_temp.circle_eval_days d where d.is_real and d.kind <> 'competitive';

  -- (b) Everyone in: a day on which every member expected in one (non-competitive) commitment kept it, three or more of them.
  select e.day, e.members, (e.day - e.start_day + 1) into everyone_day, everyone_members, everyone_span
  from (
    select d.challenge_id, d.day, min(d.start_day) as start_day, count(*) as members
    from pg_temp.circle_eval_days d
    where d.kind <> 'competitive' and d.expected
    group by d.challenge_id, d.day
    having count(*) >= 3 and count(*) filter (where not d.kept) = 0
  ) e
  order by e.day, e.challenge_id
  limit 1;

  -- (a) First commitment completed. Together: its shared target was reached. Side by side and Friendly competition:
  -- its last day is over everywhere and the group was steady across it (kept*5 >= expected*3).
  select x.done, x.id, x.members, x.span into first_day_done, first_commitment, first_members, first_span
  from (
    select g.id,
           case when g.kind = 'collective' then (g.completed_at at time zone 'UTC')::date else g.end_day end as done,
           (select count(distinct d.user_id) from pg_temp.circle_eval_days d where d.challenge_id = g.id and d.is_real) as members,
           (case when g.kind = 'collective' then (g.completed_at at time zone 'UTC')::date else g.end_day end) - g.start_day + 1 as span
    from public.group_challenges g
    where g.circle_id = circle_ref and g.start_day is not null
      and g.id in (select d.challenge_id from pg_temp.circle_eval_days d)
      and (
        (g.kind = 'collective' and g.completed_at is not null)
        or (g.kind <> 'collective' and g.end_day <= closed_through and (
          select count(*) filter (where d.kept) * 5 >= count(*) filter (where d.kept or d.expected) * 3
                 and count(*) filter (where d.kept or d.expected) > 0
          from pg_temp.circle_eval_days d where d.challenge_id = g.id))
      )
  ) x
  order by x.done, x.id::text
  limit 1;

  -- Circle days (non-competitive commitments): a person kept the day if they kept it in any; expected if expected in any.
  select min(d.day) into first_day from pg_temp.circle_eval_days d where d.kind <> 'competitive';
  if first_day is not null and first_day <= closed_through then
    for tally in
      select s.day,
             coalesce(g.present, 0) as present, coalesce(g.participating, 0) as participating, coalesce(g.kept, 0) as kept
      from generate_series(first_day::timestamp, closed_through::timestamp, interval '1 day') as s (day)
      left join (
        select p.day, count(*) as present, count(*) filter (where p.part) as participating, count(*) filter (where p.kept) as kept
        from (
          select d.user_id, d.day, bool_or(d.kept) as kept, bool_or(d.expected or d.kept) as part
          from pg_temp.circle_eval_days d
          where d.kind <> 'competitive'
          group by d.user_id, d.day
        ) p
        group by p.day
      ) g on g.day = s.day::date
      order by s.day
    loop
      -- Steady run: idle (< 2 present) and broken days start again; neutral (< 2 expected) days neither count nor break.
      if tally.present < 2 then
        run := 0;
      elsif tally.participating < 2 then
        null;
      elsif tally.kept * 5 >= tally.participating * 3 then
        run := run + 1;
        best := greatest(best, run);
        if run >= 7 and reached_7 is null then reached_7 := tally.day::date; end if;
        if run >= 30 and reached_30 is null then reached_30 := tally.day::date; end if;
      else
        run := 0;
      end if;
      -- Kept member-days, running total.
      total := total + tally.kept;
      for target_key in select unnest(array['25', '100', '500', '1000']) loop
        if total >= target_key::integer and not (reached_total ? target_key) then
          reached_total := reached_total || jsonb_build_object(target_key, to_char(tally.day::date, 'YYYY-MM-DD'));
        end if;
      end loop;
      -- Found your rhythm again: a first kept day after >= 5 quiet days opens a 3-day window.
      if tally.kept = 0 then
        if seen_kept then quiet := quiet + 1; end if;
      else
        if seen_kept and quiet >= 5 then window_start := tally.day::date; end if;
        quiet := 0;
        seen_kept := true;
        if window_start is not null then
          if tally.day::date - window_start < 3 then
            if rhythm_day is null and tally.kept >= 2 and tally.kept * 2 >= tally.present then rhythm_day := tally.day::date; end if;
          else
            window_start := null;
          end if;
        end if;
      end if;
    end loop;
  end if;

  for def in select * from public.circle_achievement_definitions order by id loop
    unlock_day := null;
    progress_value := 0;
    unlock_members := real_members;
    unlock_span := 1;
    unlock_commitment := null;
    case def.rule
      when 'first_commitment_completed' then
        if first_day_done is not null then
          unlock_day := first_day_done; unlock_members := first_members; unlock_span := first_span; unlock_commitment := first_commitment;
        end if;
      when 'everyone_kept_a_day' then
        if real_members >= def.min_members and everyone_day is not null then
          unlock_day := everyone_day; unlock_members := everyone_members; unlock_span := everyone_span;
        end if;
      when 'steady_run' then
        if real_members >= def.min_members then
          progress_value := least(best, def.target);
          unlock_day := case when def.target = 7 then reached_7 when def.target = 30 then reached_30 end;
        end if;
        unlock_span := def.target;
      when 'kept_member_days' then
        if real_members >= def.min_members then
          progress_value := least(total, def.target);
          unlock_day := (reached_total ->> def.target::text)::date;
        end if;
        unlock_span := coalesce((select count(distinct d.day) from pg_temp.circle_eval_days d where d.kind <> 'competitive'), 1);
      when 'found_rhythm_again' then
        if real_members >= def.min_members then unlock_day := rhythm_day; end if;
    end case;
    if unlock_day is not null then
      progress_value := def.target;
      insert into public.circle_achievements (circle_id, achievement_id, definition_version, evidence, commitment_id)
      values (circle_ref, def.id, def.version,
              jsonb_build_object('members', least(greatest(coalesce(unlock_members, 0), 0), 10000),
                                 'days', least(greatest(unlock_span, 1), 10000), 'version', def.version),
              unlock_commitment)
      on conflict (circle_id, achievement_id) do nothing;
      inserted := found;
      if inserted then
        fresh := fresh + 1;
        if def.reward_id is not null then
          insert into public.circle_cosmetics (circle_id, reward_id, achievement_id)
          values (circle_ref, def.reward_id, def.id)
          on conflict (circle_id, reward_id) do nothing;
        end if;
        insert into public.circle_activity_events (id, circle_id, kind, actor_id, publisher_id, idempotency_key, occurred_at, title, achievement_id)
        values (gen_random_uuid(), circle_ref, 'achievement_unlocked', null, null, 'circle-achievement|' || def.id, now(), left(def.title, 80), def.id)
        on conflict do nothing;
      end if;
    end if;
    insert into public.circle_achievement_progress (circle_id, achievement_id, progress)
    values (circle_ref, def.id, progress_value)
    on conflict (circle_id, achievement_id) do update
      set progress = greatest(public.circle_achievement_progress.progress, excluded.progress), updated_at = now()
      where public.circle_achievement_progress.progress < excluded.progress;
  end loop;
  return fresh;
end;
$$;
revoke execute on function init_authorization.run_circle_evaluation(uuid) from public, anon, authenticated;

-- A circle member asks for a fresh evaluation. Null: not a member of the circle. -1: asked too often (30 an hour per
-- person and circle). Otherwise the number of new unlocks (zero when nothing changed).
create function public.evaluate_circle_achievements(circle uuid)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null or circle is null or not public.is_circle_member(circle) then return null; end if;
  perform pg_advisory_xact_lock(hashtext('circle-achievements:' || circle::text));
  delete from public.circle_evaluation_runs r where r.user_id = me and r.circle_id = circle and r.ran_at < clock_timestamp() - interval '1 day';
  if (select count(*) from public.circle_evaluation_runs r
      where r.user_id = me and r.circle_id = circle and r.ran_at > clock_timestamp() - interval '1 hour') >= 30 then
    return -1;
  end if;
  insert into public.circle_evaluation_runs (user_id, circle_id) values (me, circle);
  return init_authorization.run_circle_evaluation(circle);
end;
$$;
revoke execute on function public.evaluate_circle_achievements(uuid) from public, anon;
grant execute on function public.evaluate_circle_achievements(uuid) to authenticated;

-- Unlocks, progress and owned decorations for the circles the caller is in (or one of them), as one document each.
create function public.circle_achievement_overview(for_circle uuid default null)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'circle_id', c.id,
    'unlocks', coalesce((
      select jsonb_agg(jsonb_build_object(
        'achievement_id', a.achievement_id, 'unlocked_at', a.unlocked_at, 'version', a.definition_version,
        'evidence', a.evidence, 'commitment_id', a.commitment_id) order by a.unlocked_at, a.achievement_id)
      from public.circle_achievements a where a.circle_id = c.id), '[]'::jsonb),
    'progress', coalesce((
      select jsonb_agg(jsonb_build_object('achievement_id', p.achievement_id, 'progress', p.progress) order by p.achievement_id)
      from public.circle_achievement_progress p where p.circle_id = c.id), '[]'::jsonb),
    'rewards', coalesce((select jsonb_agg(k.reward_id order by k.reward_id) from public.circle_cosmetics k where k.circle_id = c.id), '[]'::jsonb)
  ) order by c.id), '[]'::jsonb)
  from public.circles c
  where public.is_circle_member(c.id) and (for_circle is null or c.id = for_circle);
$$;
revoke execute on function public.circle_achievement_overview(uuid) from public, anon;
grant execute on function public.circle_achievement_overview(uuid) to authenticated;

-- 6. Decorations ---------------------------------------------------------------------------------------------------------

-- A decoration earned by a circle (the two in `circle_achievement_definitions.reward_id`) can only be on a pod whose circle
-- owns it, whoever writes the row. Free decorations are unaffected.
create function public.guard_circle_pod_decoration()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.pod_decoration_id is not null
     and (tg_op = 'INSERT' or new.pod_decoration_id is distinct from old.pod_decoration_id)
     and exists (select 1 from public.circle_achievement_definitions d where d.reward_id = 'decoration:' || new.pod_decoration_id)
     and not exists (select 1 from public.circle_cosmetics k where k.circle_id = new.id and k.reward_id = 'decoration:' || new.pod_decoration_id) then
    raise exception 'this circle has not earned that decoration' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke execute on function public.guard_circle_pod_decoration() from public, anon, authenticated;
create trigger circles_guard_pod_decoration
  before insert or update of pod_decoration_id on public.circles
  for each row execute function public.guard_circle_pod_decoration();

-- Owner or admin sets the pod's decoration to one the circle owns (or a free one, or none). Returns false when refused.
create function public.apply_circle_decoration(circle uuid, reward text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  decoration text;
begin
  if (select auth.uid()) is null or circle is null or not public.is_circle_admin(circle) then return false; end if;
  if reward is null then
    update public.circles set pod_decoration_id = null where id = circle;
    return true;
  end if;
  if reward !~ '^decoration:[a-z0-9_]{1,32}$' then return false; end if;
  decoration := split_part(reward, ':', 2);
  if exists (select 1 from public.circle_achievement_definitions d where d.reward_id = reward)
     and not exists (select 1 from public.circle_cosmetics k where k.circle_id = circle and k.reward_id = reward) then
    return false;
  end if;
  update public.circles set pod_decoration_id = decoration where id = circle;
  return found;
end;
$$;
revoke execute on function public.apply_circle_decoration(uuid, text) from public, anon;
grant execute on function public.apply_circle_decoration(uuid, text) to authenticated;

-- 7. Unlocks without trusting the client: after a contribution --------------------------------------------------------------

-- 0019's record_commitment_contribution, unchanged except for the last step: it asks for an evaluation of the circle, at
-- most once a minute per circle, and never lets a failed evaluation undo the contribution.
create or replace function public.record_commitment_contribution(challenge_ref uuid, for_day date, day_value numeric, day_completed boolean)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  room public.group_challenges;
  member public.challenge_members;
  today date;
begin
  select * into room from public.group_challenges c where c.id = challenge_ref;
  select * into member from public.challenge_members m where m.challenge_id = challenge_ref and m.user_id = me;
  if me is null or not found or room.start_day is null then return false; end if;
  if member.state <> 'joined' or room.ended_at is not null or room.completed_at is not null then return false; end if;
  -- The end day has finished in every time zone when UTC-12 reaches the next midnight.
  if now() >= ((room.end_day + 1)::timestamp at time zone 'Etc/GMT+12') then return false; end if;
  today := init_authorization.local_today(member.time_zone);
  if for_day < room.start_day or for_day > room.end_day or for_day > today then return false; end if;
  -- One person's day can't be many times what they set out to do: no completing a shared target alone in one call.
  if day_value is null or day_value < 0
     or day_value > least(10000000, greatest(room.daily_target, coalesce(member.individual_target, 0)) * 10) then
    return false;
  end if;
  if room.metric_sharing = 'personal_only' and day_value <> 0 then return false; end if;
  if room.kind = 'competitive' and not member.competitive_consent then return false; end if;
  insert into public.commitment_contributions (challenge_id, user_id, day, idempotency_key, value, completed, recorded_at)
  values (challenge_ref, me, for_day, challenge_ref::text || '|' || me::text || '|' || to_char(for_day, 'YYYY-MM-DD'),
          day_value, coalesce(day_completed, false), now())
  on conflict (challenge_id, user_id, day) do update
    set value = excluded.value, completed = excluded.completed, recorded_at = excluded.recorded_at;
  if room.kind = 'collective' and room.target_period = 'overall' and room.target > 0
     and init_authorization.commitment_total_for(challenge_ref, null, false) >= room.target then
    update public.group_challenges set completed_at = now() where id = challenge_ref and completed_at is null;
  end if;
  if room.circle_id is not null
     and not exists (select 1 from public.circle_evaluation_runs r where r.circle_id = room.circle_id and r.ran_at > clock_timestamp() - interval '1 minute') then
    begin
      insert into public.circle_evaluation_runs (user_id, circle_id) values (me, room.circle_id);
      perform init_authorization.run_circle_evaluation(room.circle_id);
    exception when others then
      null;
    end;
  end if;
  return true;
end;
$$;
