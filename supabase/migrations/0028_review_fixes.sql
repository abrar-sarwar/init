-- 0028_review_fixes.sql
-- Server-side fixes from the security/architecture review of the accountability release candidate (docs/PHASE6_COORDINATION.md,
-- findings R1-F1, F3, F6, F7, F8 and R2-H4, M3, L2). Create-or-replace plus one table: nothing here is applied to a hosted
-- database. supabase/tests/review_fixes.sql reproduces each finding (it fails on a chain without this file) and pins each fix.
--
-- A1  challenge_finished_with_others (0019), behind `pod-power`, `challenge-finisher`, the `challenge_completed` feed event and
--     so behind the profile banner `podpower` and frame `finisher` (0027): had no day or lead rule, so two accounts of one person
--     could earn them in minutes through create_group_challenge / record_challenge_contribution. Now it needs what 0023 asks of
--     a real group: at least TWO distinct contributors, each with contributions on at least THREE distinct UTC days that
--     began at least 24 hours after the challenge was created (so the earliest a pair can finish is about three calendar days
--     after creation, never in one sitting), plus the target reached for pod-power. Finisher keeps its documented meaning
--     ("ended or reached its target"), with the same contributor rule on both branches. Blocks stay as before (not involved).
-- A3  The 0023 "ceiling guard" (a member at 10x the daily target on 3 days is ignored) is REMOVED, in circle_member_days (so also
--     in claim_circle_member_reward) and in the Swift CircleAchievementEvaluator. record_commitment_contribution CLAMPS a day to
--     the ceiling instead of refusing it, so an honest over-achiever's day is kept and counted at the ceiling. Evidence never
--     discounts progress. (The SQL/Swift ceiling-count mismatch is moot: nothing counts ceiling days any more.)
-- A4  can_see_cosmetics (0024): the challenge_members branch only counts CURRENT members (joined or paused, not left, not removed).
-- A5  claim_circle_member_reward is throttled to ten heavy checks an hour per person and circle ('throttled' is a clean refusal,
--     mapped by the app like 'rejected'); its cheap refusals still answer first and use none of the budget. The contribution
--     hook now also prunes circle_evaluation_runs older than two days for the whole circle (it used to be only the evaluating
--     caller's own rows inside evaluate_circle_achievements).
-- A6  list_group_challenges (0012, the legacy "With friends" list) returns only legacy challenges (start_day is null), and
--     respond_to_challenge(accept = true) refuses a commitment with a clear error: commitments are joined with
--     join_group_commitment (own time zone, sharing, tracking). Declining a commitment invitation is unchanged.
-- A7  A WEEKLY Together commitment can complete 'First one together' (0023 only recognised overall targets, via completed_at).
--     Rule (weekly_together_complete, mirrored by CommitmentEngine.weeklyTogetherCompleted in Swift): once the end day is over
--     in every zone, every FULL Monday-to-Sunday week inside the window that anybody was expected on (not wholly rest days or
--     pauses) reached the shared weekly target, and at least one such week exists. A partial first or last week is never
--     judged. A week that fell short simply means "not completed yet" (nothing is said about a miss and the commitment stays
--     ongoing / shown as it is). Evaluated, never stored: a weekly commitment does not set completed_at, so it never closes
--     contributions early.
-- A8  evaluate_circle_achievements already answers -1 when asked more than 30 times an hour for one person and circle, and
--     null when the caller is not a member. -1 is the 'throttled' signal: it is a normal answer, not an error. Documented here
--     and pinned by review_fixes.sql.

-- 1. A1: challenges finished with others ---------------------------------------------------------------------------------------
create or replace function init_authorization.challenge_finished_with_others(challenge_ref uuid, who uuid, needs_target_reached boolean)
returns boolean
language sql stable security definer set search_path = ''
as $$
  with g as (
    select * from public.group_challenges c where c.id = challenge_ref
  ),
  -- A real contributor: contributions on at least three distinct UTC days that began 24 hours or more after creation.
  -- recorded_at is bounded above by the server clock (record_challenge_contribution refuses anything later than now + 5 min)
  -- and below by the challenge's start, so these days cannot be invented, only waited for.
  solid as (
    select k.user_id
    from public.challenge_contributions k, g
    where k.challenge_id = g.id
      and (((k.recorded_at at time zone 'UTC')::date)::timestamp at time zone 'UTC') >= g.created_at + interval '24 hours'
    group by k.user_id
    having count(distinct (k.recorded_at at time zone 'UTC')::date) >= 3
  )
  select exists (
    select 1 from g
    join public.challenge_members cm on cm.challenge_id = g.id and cm.user_id = who
    where who in (select s.user_id from solid s)
      and (select count(*) from solid) >= 2
      and (
        (not needs_target_reached and g.ends_at <= now())
        or (g.kind = 'collective' and g.target > 0
            and (select coalesce(sum(k.amount), 0) from public.challenge_contributions k where k.challenge_id = g.id) >= g.target)
      )
  );
$$;
revoke execute on function init_authorization.challenge_finished_with_others(uuid, uuid, boolean) from public, anon, authenticated;

-- 2. A4: who may see a person's cosmetics -------------------------------------------------------------------------------------
create or replace function init_authorization.can_see_cosmetics(owner uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null
    and (
      owner = (select auth.uid())
      or (
        not init_authorization.is_blocked_with(owner)
        and (
          exists (
            select 1 from public.friendships f
            where f.accepted_at is not null
              and ((f.requester_id = (select auth.uid()) and f.recipient_id = owner)
                or (f.recipient_id = (select auth.uid()) and f.requester_id = owner))
          )
          or exists (
            select 1 from public.circle_members a
            join public.circle_members b on b.circle_id = a.circle_id
            where a.user_id = (select auth.uid()) and b.user_id = owner
          )
          or exists (
            select 1 from public.challenge_members a
            join public.challenge_members b on b.challenge_id = a.challenge_id
            where a.user_id = (select auth.uid()) and b.user_id = owner
              and a.state in ('joined', 'paused') and a.left_at is null
              and b.state in ('joined', 'paused') and b.left_at is null
          )
        )
      )
    );
$$;
grant execute on function init_authorization.can_see_cosmetics(uuid) to authenticated;

-- 3. A6: commitments are not legacy challenges ------------------------------------------------------------------------------
-- Same signature and columns as 0012's; only legacy challenges (no start day) are listed. A group commitment is listed by
-- list_group_commitments and its open invitations by list_my_commitment_invitations (0021).
create or replace function public.list_group_challenges()
returns table (id uuid, "creatorID" uuid, "circleID" uuid, title text, detail text, kind text, measure jsonb, target numeric,
  categories text[], "startsAt" timestamptz, "endsAt" timestamptz, "createdAt" timestamptz, "myStatus" text)
language sql stable security definer set search_path = ''
as $$
  select c.id, c.creator_id, c.circle_id, c.title, c.detail, c.kind, c.measure, c.target, c.categories, c.starts_at, c.ends_at,
    c.created_at,
    case
      when exists (select 1 from public.challenge_members m where m.challenge_id = c.id and m.user_id = (select auth.uid()) and m.left_at is null)
        then 'member'
      else (select i.status from public.challenge_invitations i where i.challenge_id = c.id and i.invitee_id = (select auth.uid()))
    end
  from public.group_challenges c
  where c.start_day is null and init_authorization.can_see_challenge(c.id)
  order by c.ends_at;
$$;

-- Replaces 0016's: accepting a COMMITMENT is refused with an error that names the right call.
create or replace function public.respond_to_challenge(challenge_ref uuid, accept boolean)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if exists (select 1 from public.challenge_members m where m.challenge_id = challenge_ref and m.user_id = me and m.state = 'removed') then
    return false;
  end if;
  -- A group COMMITMENT (a row with a start day) is joined with join_group_commitment, which takes the member's own time zone
  -- and sharing choice. Accepting here would insert a member with defaults (UTC, no sharing choice, no tracking link).
  -- Declining stays here. Only someone who may see the commitment is told why; anyone else gets the usual false.
  if accept and exists (select 1 from public.group_challenges c where c.id = challenge_ref and c.start_day is not null)
     and init_authorization.can_see_challenge(challenge_ref) then
    raise exception 'a group commitment is joined with join_group_commitment, not respond_to_challenge' using errcode = '22023';
  end if;
  update public.challenge_invitations
  set status = case when accept then 'accepted' else 'declined' end, updated_at = now()
  where challenge_id = challenge_ref and invitee_id = me and status = 'pending'
    and exists (select 1 from public.group_challenges c where c.id = challenge_ref and c.ends_at > now()
                and c.ended_at is null and c.completed_at is null and not init_authorization.is_blocked_with(c.creator_id));
  if not found then
    return false;
  end if;
  if accept then
    insert into public.challenge_members (challenge_id, user_id) values (challenge_ref, me)
    on conflict (challenge_id, user_id) do update set left_at = null, state = 'joined', exit_day = null
      where public.challenge_members.state = 'left';
  end if;
  return true;
end;
$$;

-- 4. A3 / A7: the days circle rules read (no ceiling guard) and the weekly Together rule ---------------------------------------
create or replace function init_authorization.circle_member_days(circle_ref uuid)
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
    where (g.d::date)::timestamp at time zone 'Etc/GMT-14' >= cs.created_at + interval '24 hours'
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

-- Weekly Together (A7). Reads the temp table run_circle_evaluation fills (pg_temp.circle_eval_days: the countable member-days
-- of the circle's qualifying commitments), so the days a week is "expected" on follow the same lead, blocks, exits, rest
-- days and pauses as every other rule. Totals are the server's own `commitment_total_for` (a week's sum, blocked people left
-- out relative to the caller), the arithmetic the commitment itself shows.
create or replace function init_authorization.weekly_together_complete(challenge_ref uuid, closed_through date)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  room public.group_challenges;
  week_start date;
  judged integer := 0;
begin
  select * into room from public.group_challenges c where c.id = challenge_ref;
  if not found or room.kind <> 'collective' or room.target_period <> 'weekly' or room.target <= 0
     or room.start_day is null or room.end_day > closed_through then
    return false;
  end if;
  for week_start in
    select s.w::date
    from generate_series(date_trunc('week', room.start_day::timestamp), room.end_day::timestamp, interval '7 days') as s (w)
    -- Full Monday-to-Sunday weeks only; a partial first or last week is never judged.
    where s.w::date >= room.start_day and s.w::date + 6 <= room.end_day
  loop
    -- A week nobody was expected on (every member resting or paused all of it) is neutral: it neither counts nor falls short.
    if not exists (select 1 from pg_temp.circle_eval_days d
                   where d.challenge_id = challenge_ref and d.expected and d.day between week_start and week_start + 6) then
      continue;
    end if;
    judged := judged + 1;
    if init_authorization.commitment_total_for(challenge_ref, week_start, true) < room.target then
      return false;
    end if;
  end loop;
  return judged >= 1;
end;
$$;
revoke execute on function init_authorization.weekly_together_complete(uuid, date) from public, anon, authenticated;

create or replace function init_authorization.run_circle_evaluation(circle_ref uuid)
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

  -- (a) First commitment completed. Together: its shared target was reached (an overall target: `completed_at`; a weekly
  -- target: every judged full week met it, see weekly_together_complete). Side by side and Friendly competition:
  -- its last day is over everywhere and the group was steady across it (kept*5 >= expected*3).
  select x.done, x.id, x.members, x.span into first_day_done, first_commitment, first_members, first_span
  from (
    select g.id,
           case when g.kind = 'collective' then coalesce((g.completed_at at time zone 'UTC')::date, g.end_day) else g.end_day end as done,
           (select count(distinct d.user_id) from pg_temp.circle_eval_days d where d.challenge_id = g.id and d.is_real) as members,
           (case when g.kind = 'collective' then coalesce((g.completed_at at time zone 'UTC')::date, g.end_day) else g.end_day end) - g.start_day + 1 as span
    from public.group_challenges g
    where g.circle_id = circle_ref and g.start_day is not null
      and g.id in (select d.challenge_id from pg_temp.circle_eval_days d)
      and (
        (g.kind = 'collective' and (g.completed_at is not null
                                    or (g.target_period = 'weekly' and init_authorization.weekly_together_complete(g.id, closed_through))))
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

-- 5. A5: claim throttle bookkeeping, the clamp, and pruning ------------------------------------------------------------------
create table public.circle_reward_claim_runs (
  user_id uuid not null references public.profiles (id) on delete cascade,
  circle_id uuid not null references public.circles (id) on delete cascade,
  ran_at timestamptz not null default clock_timestamp()
);
create index circle_reward_claim_runs_recent on public.circle_reward_claim_runs (circle_id, user_id, ran_at desc);
alter table public.circle_reward_claim_runs enable row level security;
revoke all on table public.circle_reward_claim_runs from public, anon, authenticated;
-- Bookkeeping for the throttle: a person sees only their own rows, and nothing is writable by an API role (like 0023's runs).
grant select on table public.circle_reward_claim_runs to authenticated;
create policy "circle reward claim runs: own rows" on public.circle_reward_claim_runs for select to authenticated
  using (user_id = (select auth.uid()));

-- Replaces 0023's: a day above the ceiling is clamped to it (A3) and the hook prunes stale evaluation runs (A5).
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
  -- One person's day can't be many times what they set out to do: no completing a shared target alone in one call. A day above
  -- the ceiling is CLAMPED to it, never refused and never held against the person (0028: an honest 12 km run against a 1 km
  -- target is still a kept day; evidence never discounts progress). The clamp bounds what is stored and summed.
  if day_value is null or day_value < 0 then
    return false;
  end if;
  day_value := least(day_value, least(10000000, greatest(room.daily_target, coalesce(member.individual_target, 0)) * 10));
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
      -- Bookkeeping stays small: runs older than two days are of no use to any rate limit (any member's, not only mine).
      delete from public.circle_evaluation_runs r where r.circle_id = room.circle_id and r.ran_at < clock_timestamp() - interval '2 days';
      insert into public.circle_evaluation_runs (user_id, circle_id) values (me, room.circle_id);
      perform init_authorization.run_circle_evaluation(room.circle_id);
    exception when others then
      null;
    end;
  end if;
  return true;
end;
$$;

-- Replaces 0027's: same rules and answers, plus the hourly throttle on the heavy check (A5). The days it reads come from
-- circle_member_days, which no longer ignores anyone for sitting at the ceiling (A3).
create or replace function public.claim_circle_member_reward(target_circle uuid, circle_achievement text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  unlocked timestamptz;
  unlock_day date;
  def public.reward_definitions;
  key text;
  inserted integer;
begin
  if me is null or target_circle is null or circle_achievement is null then
    return 'rejected';
  end if;
  -- A CURRENT member only: a person who left or was removed has no row.
  if not exists (select 1 from public.circle_members m where m.circle_id = target_circle and m.user_id = me) then
    return 'rejected';
  end if;
  -- The circle must hold the achievement (only the server's evaluator writes this).
  select a.unlocked_at into unlocked from public.circle_achievements a
  where a.circle_id = target_circle and a.achievement_id = circle_achievement;
  if not found then
    return 'rejected';
  end if;
  -- The profile reward sourced from this circle achievement. None means this achievement gives nothing to wear.
  select * into def from public.reward_definitions d
  where d.source_type = 'achievement' and d.source_ref = circle_achievement and d.kind in ('profileframe', 'profilebanner')
  order by d.id limit 1;
  if not found then
    return 'rejected';
  end if;
  key := 'grant:' || def.id || ':' || def.source_type || ':' || def.source_ref;
  if exists (select 1 from public.cosmetic_inventory i where i.user_id = me and i.cosmetic_ref = def.id) then
    return 'already';
  end if;
  -- Throttle (0028): the check below recomputes the whole circle's days. Ten of them an hour per person and circle; the
  -- answer is 'throttled' (a clean refusal the app treats like any other "not now", never an error). Everything above this
  -- line is cheap and answers first: not a member, no such unlock, an achievement with no profile reward, already owned.
  delete from public.circle_reward_claim_runs r where r.user_id = me and r.circle_id = target_circle and r.ran_at < clock_timestamp() - interval '1 day';
  if (select count(*) from public.circle_reward_claim_runs r
      where r.user_id = me and r.circle_id = target_circle and r.ran_at > clock_timestamp() - interval '1 hour') >= 10 then
    return 'throttled';
  end if;
  insert into public.circle_reward_claim_runs (user_id, circle_id) values (me, target_circle);
  -- Real participation: three or more distinct kept days in one commitment the circle rules count, up to the unlock.
  unlock_day := (unlocked at time zone 'Etc/GMT-14')::date;
  if not exists (
    select 1
    from init_authorization.circle_member_days(target_circle) d
    where d.user_id = me and d.is_real
    group by d.challenge_id
    having count(*) filter (where d.kept and d.day <= unlock_day) >= 3
  ) then
    return 'rejected';
  end if;
  insert into public.cosmetic_inventory (user_id, cosmetic_ref, source_type, source_ref, grant_key, verified)
  values (me, def.id, def.source_type, def.source_ref, key, true)
  on conflict do nothing;
  get diagnostics inserted = row_count;
  if inserted = 0 then
    return 'already';
  end if;
  insert into public.reward_grants (user_id, grant_key, cosmetic_ref, source_type, source_ref, basis_achievement)
  values (me, key, def.id, def.source_type, def.source_ref, null)
  on conflict do nothing;
  return 'granted';
end;
$$;
revoke execute on function public.claim_circle_member_reward(uuid, text) from public, anon;
grant execute on function public.claim_circle_member_reward(uuid, text) to authenticated;

-- 6. A8: evaluate_circle_achievements -----------------------------------------------------------------------------------
-- Unchanged. Answers: null = not a member; -1 = THROTTLED (more than 30 an hour for this person and circle), a normal answer
-- and not an error, so a client that evaluates every circle can read it and stop quietly; n >= 0 = new unlocks.
comment on function public.evaluate_circle_achievements(uuid) is
  'null: caller is not a member of the circle. -1: throttled (30 an hour per person and circle), not an error. n >= 0: new unlocks.';
