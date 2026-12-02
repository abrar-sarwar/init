-- 0019_authorization_hardening.sql
-- Fixes verified authorization findings in 0012, 0016, 0017 and 0018. Additive (create or replace, new columns,
-- revokes); not applied to any hosted database. supabase/tests/authorization_hardening.sql reproduces each flaw.
--
-- H1   the "hide my name" stand-in is a random per-membership alias, not a hash of public ids.
-- H2a  group_challenge_standings no longer answers for commitments (it ignored hides_name / sharing_detail).
-- H2b  authenticated can no longer select challenge_members directly; the SECURITY DEFINER list functions are the API.
-- M1   achievement windows are enforced; pod-power and challenge-finisher need two contributing members; legacy
--      challenges can't start in the past. Device-evaluated unlocks stay self-reported (docs/SECURITY.md).
-- M2   circle-wide visibility applies to commitments only, never to invitee-only legacy challenges.
-- M3   only current members (and current circle members) see totals, rosters and amounts.
-- M4   circle-wide feed events are verified against server data with server-built keys and titles; personal keys are
--      unique per publisher; publishing is capped per person per day.
-- M5   deleting an account deletes the personal feed events that name it.
-- M6   a competitive commitment needs a metric source the server classifies as rankable.
-- L1   leaving, removal and rejoining close open pause spans.
-- L2   commitment_total withholds the number when it would let a viewer recover a hidden amount.
-- L3   one member's day is capped at ten times their daily target.
-- L5   reaction and encouragement caps take a per-person lock before counting.
-- L6   removing someone from a commitment needs to outrank them (owner > admin > member).
-- L7   time zone, personal target and pauses reach only the member themself or an admin.
-- L9   claim_reward answers 'already' when a concurrent claim won the insert.
-- L4 (zone shifting "today") does not reproduce as stated: every tz database zone is within UTC-12..UTC+14, so the
--      local date is always within one day of the UTC date already. It is left unchanged.
-- L8 (creator deletion cascades through a shared commitment) is deferred.

-- 1. Helpers ------------------------------------------------------------------------------------------------------

create function init_authorization.local_today(zone text)
returns date
language sql stable security definer set search_path = ''
as $$
  select (now() at time zone case when init_authorization.valid_time_zone(zone) then zone else 'UTC' end)::date;
$$;
revoke execute on function init_authorization.local_today(text) from public, anon, authenticated;

-- Closes any span that is still open on `last_day` (a span that would begin after it is dropped).
create function init_authorization.close_open_pauses(spans jsonb, last_day date)
returns jsonb
language sql immutable set search_path = ''
as $$
  select coalesce(jsonb_agg(
    case when e.value ->> 'through' is null
      then e.value || jsonb_build_object('through', to_char(last_day, 'YYYY-MM-DD')) else e.value end), '[]'::jsonb)
  from jsonb_array_elements(spans) as e (value)
  where not (e.value ->> 'through' is null and (e.value ->> 'from')::date > last_day);
$$;
revoke execute on function init_authorization.close_open_pauses(jsonb, date) from public, anon, authenticated;

-- A collective challenge the person contributed to that at least two different people contributed to, and which has
-- ended or reached its shared target. Backs pod-power, challenge-finisher and the challenge_completed event.
create function init_authorization.challenge_finished_with_others(challenge_ref uuid, who uuid, needs_target_reached boolean)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.group_challenges g
    join public.challenge_members cm on cm.challenge_id = g.id and cm.user_id = who
    where g.id = challenge_ref
      and exists (select 1 from public.challenge_contributions k where k.challenge_id = g.id and k.user_id = who)
      and (select count(distinct k.user_id) from public.challenge_contributions k where k.challenge_id = g.id) >= 2
      and (
        (not needs_target_reached and g.ends_at <= now())
        or (g.kind = 'collective' and g.target > 0
            and (select coalesce(sum(k.amount), 0) from public.challenge_contributions k where k.challenge_id = g.id) >= g.target)
      )
  );
$$;
revoke execute on function init_authorization.challenge_finished_with_others(uuid, uuid, boolean) from public, anon, authenticated;

-- 2. H1 / H2b: aliases, and no direct reads of the members table ---------------------------------------------------

-- Existing rows get their own random value from the volatile default.
alter table public.challenge_members add column alias uuid not null default gen_random_uuid();
create unique index challenge_members_alias on public.challenge_members (alias);

revoke select on table public.challenge_members from public, anon, authenticated;
drop policy "challenge members: fellow members" on public.challenge_members;

-- 3. M2 / M3: who counts as a participant -------------------------------------------------------------------------

create or replace function init_authorization.is_challenge_member(challenge_ref uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.challenge_members m
    join public.group_challenges c on c.id = m.challenge_id
    where m.challenge_id = challenge_ref and m.user_id = (select auth.uid())
      and m.state in ('joined', 'paused') and m.left_at is null
      and (c.circle_id is null or public.is_circle_member(c.circle_id))
  );
$$;

-- Circle members see their circle's commitments (not its invitee-only legacy challenges), unless removed from one.
-- Someone no longer in the circle sees nothing of a circle challenge, whatever rows they once had.
create or replace function init_authorization.can_see_challenge(challenge_ref uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.group_challenges c
    where c.id = challenge_ref
      and (c.circle_id is null or public.is_circle_member(c.circle_id))
      and (
        c.creator_id = (select auth.uid())
        or exists (select 1 from public.challenge_members m
                   where m.challenge_id = c.id and m.user_id = (select auth.uid())
                     and m.state in ('joined', 'paused') and m.left_at is null)
        or exists (select 1 from public.challenge_invitations i
                   where i.challenge_id = c.id and i.invitee_id = (select auth.uid()) and i.status in ('pending', 'accepted'))
        or (c.circle_id is not null and c.start_day is not null
            and not exists (select 1 from public.challenge_members m
                            where m.challenge_id = c.id and m.user_id = (select auth.uid()) and m.state = 'removed'))
      )
      and not init_authorization.is_blocked_with(c.creator_id)
  );
$$;

-- 4. H2a / H1 / L7: standings, roster and days ---------------------------------------------------------------------

create or replace function public.group_challenge_standings(challenge_ref uuid)
returns table ("userID" uuid, "displayName" text, total numeric, "joinedAt" timestamptz)
language sql stable security definer set search_path = ''
as $$
  select m.user_id, p.display_name, coalesce(sum(x.amount), 0), m.joined_at
  from public.challenge_members m
  join public.public_profiles p on p.id = m.user_id
  left join public.challenge_contributions x on x.challenge_id = m.challenge_id and x.user_id = m.user_id
  where m.challenge_id = challenge_ref and m.left_at is null
    and init_authorization.is_challenge_member(challenge_ref)
    -- Commitments have names that can be hidden and amounts that can be withheld: use the commitment functions.
    and not exists (select 1 from public.group_challenges c where c.id = challenge_ref and c.start_day is not null)
  group by m.user_id, p.display_name, m.joined_at
  order by m.joined_at, m.user_id;
$$;

create or replace function public.list_commitment_participants(challenge_ref uuid)
returns table ("userID" uuid, "displayName" text, state text, "timeZone" text, sharing text, "competitiveConsent" boolean,
  "individualTarget" numeric, "joinedAt" timestamptz, "restDays" date[], pauses jsonb, "exitDay" date, "hidesName" boolean)
language sql stable security definer set search_path = ''
as $$
  select
    case when m.hides_name and m.user_id <> (select auth.uid()) then m.alias else m.user_id end,
    case when m.hides_name and m.user_id <> (select auth.uid()) then null else p.display_name end,
    m.state,
    -- Zone, personal target and pauses are the member's own business (and their admin's).
    case when m.user_id = (select auth.uid()) or init_authorization.is_commitment_admin(challenge_ref) then m.time_zone else 'UTC' end,
    m.sharing_detail, m.competitive_consent,
    case when m.user_id = (select auth.uid()) or init_authorization.is_commitment_admin(challenge_ref) then m.individual_target end,
    m.joined_at,
    coalesce((select array_agg(r.day order by r.day) from public.commitment_rest_days r
              where r.challenge_id = m.challenge_id and r.user_id = m.user_id), '{}'),
    case when m.user_id = (select auth.uid()) or init_authorization.is_commitment_admin(challenge_ref) then m.pauses else '[]'::jsonb end,
    m.exit_day, m.hides_name
  from public.challenge_members m
  join public.public_profiles p on p.id = m.user_id
  where m.challenge_id = challenge_ref
    and init_authorization.can_see_challenge(challenge_ref)
    and (init_authorization.is_challenge_member(challenge_ref) or exists (
      select 1 from public.group_challenges c where c.id = challenge_ref and c.circle_id is not null and public.is_circle_member(c.circle_id)))
  order by m.joined_at, m.user_id;
$$;

create or replace function public.list_commitment_contributions(challenge_ref uuid)
returns table ("userID" uuid, day date, value numeric, completed boolean, "recordedAt" timestamptz)
language sql stable security definer set search_path = ''
as $$
  select
    case when m.hides_name and m.user_id <> (select auth.uid()) then m.alias else m.user_id end,
    x.day,
    case when c.metric_sharing = 'personal_only' then 0
         when m.user_id = (select auth.uid()) or m.sharing_detail = 'amount' then x.value
         else 0 end,
    case when c.metric_sharing = 'personal_only' then x.completed
         when m.user_id = (select auth.uid()) or m.sharing_detail = 'amount' then x.completed
         else (x.completed or x.value >= coalesce(m.individual_target, c.daily_target)) end,
    x.recorded_at
  from public.group_challenges c
  join public.challenge_members m on m.challenge_id = c.id
  join public.commitment_contributions x on x.challenge_id = c.id and x.user_id = m.user_id
  where c.id = challenge_ref
    and init_authorization.can_see_challenge(challenge_ref)
    and (init_authorization.is_challenge_member(challenge_ref) or (c.circle_id is not null and public.is_circle_member(c.circle_id)))
    and not init_authorization.is_blocked_with(m.user_id)
  order by x.day, x.user_id;
$$;

-- 5. L2: the group total -------------------------------------------------------------------------------------------

-- With fewer than three contributors, and someone else's amount withheld, the number would let the viewer subtract
-- their own and read the other person's: then only "target reached" (the target itself) is answered, otherwise null.
create or replace function public.commitment_total(challenge_ref uuid)
returns numeric
language plpgsql stable security definer set search_path = ''
as $$
declare
  room public.group_challenges;
  member public.challenge_members;
  me uuid := (select auth.uid());
  week_start date;
  total numeric;
  contributors integer;
  withheld boolean;
begin
  select * into room from public.group_challenges c where c.id = challenge_ref;
  if not found or not init_authorization.can_see_challenge(challenge_ref) then return null; end if;
  select * into member from public.challenge_members m where m.challenge_id = challenge_ref and m.user_id = me;
  week_start := case when room.target_period = 'weekly'
    then date_trunc('week', init_authorization.local_today(case when found then member.time_zone else 'UTC' end)::timestamp)::date end;
  total := init_authorization.commitment_total_for(challenge_ref, week_start, true);
  if room.metric_sharing = 'personal_only' then return total; end if;
  select count(distinct x.user_id), coalesce(bool_or(x.user_id <> me and m.sharing_detail = 'completion_only'), false)
  into contributors, withheld
  from public.commitment_contributions x
  join public.challenge_members m on m.challenge_id = x.challenge_id and m.user_id = x.user_id
  where x.challenge_id = challenge_ref and x.day between room.start_day and room.end_day
    and (m.exit_day is null or x.day <= m.exit_day)
    and (week_start is null or date_trunc('week', x.day::timestamp)::date = week_start)
    and not init_authorization.is_blocked_with(x.user_id);
  if withheld and contributors < 3 then
    return case when room.target > 0 and total >= room.target then room.target end;
  end if;
  return total;
end;
$$;

-- 6. L3 / L1 / L6: member actions ----------------------------------------------------------------------------------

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
  return true;
end;
$$;

create or replace function public.leave_group_challenge(challenge_ref uuid)
returns boolean
language sql security definer set search_path = ''
as $$
  with changed as (
    update public.challenge_members m
    set state = 'left', left_at = now(),
        exit_day = init_authorization.local_today(m.time_zone),
        pauses = init_authorization.close_open_pauses(m.pauses, init_authorization.local_today(m.time_zone))
    where m.challenge_id = challenge_ref and m.user_id = (select auth.uid()) and m.left_at is null
    returning 1
  )
  select exists (select 1 from changed);
$$;

create or replace function public.join_group_commitment(
  challenge_ref uuid, member_zone text, member_sharing text, member_consent boolean, member_target numeric
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  room public.group_challenges;
  existing public.challenge_members;
  sharing text := member_sharing;
  consent boolean := coalesce(member_consent, false);
begin
  select * into room from public.group_challenges c where c.id = challenge_ref;
  if me is null or not found or room.ended_at is not null or room.completed_at is not null or room.ends_at <= now() then return false; end if;
  if not init_authorization.can_see_challenge(challenge_ref) then return false; end if;
  if not init_authorization.valid_time_zone(member_zone) or sharing not in ('completion_only', 'amount') then return false; end if;
  if member_target is not null and (member_target <= 0 or member_target > 10000000) then return false; end if;
  consent := consent and room.kind = 'competitive';
  if room.metric_sharing = 'personal_only' then sharing := 'completion_only'; end if;
  if consent then sharing := 'amount'; end if;

  select * into existing from public.challenge_members m where m.challenge_id = challenge_ref and m.user_id = me;
  if found then
    if existing.state = 'removed' then return false; end if;
    update public.challenge_members
    set state = 'joined', left_at = null, exit_day = null, time_zone = member_zone, sharing_detail = sharing,
        competitive_consent = consent, individual_target = member_target,
        pauses = init_authorization.close_open_pauses(pauses, init_authorization.local_today(member_zone) - 1)
    where challenge_id = challenge_ref and user_id = me and state in ('left', 'joined');
    return found;
  end if;
  if not (
    exists (select 1 from public.challenge_invitations i where i.challenge_id = challenge_ref and i.invitee_id = me and i.status in ('pending', 'accepted'))
    or (room.circle_id is not null and public.is_circle_member(room.circle_id))
  ) then
    return false;
  end if;
  insert into public.challenge_members (challenge_id, user_id, time_zone, sharing_detail, competitive_consent, individual_target)
  values (challenge_ref, me, member_zone, sharing, consent, member_target);
  update public.challenge_invitations set status = 'accepted', updated_at = now()
  where challenge_id = challenge_ref and invitee_id = me and status = 'pending';
  return true;
end;
$$;

-- The caller must outrank the target: the circle owner outranks admins, admins outrank members. A circle-less
-- commitment has its creator as the only admin.
create or replace function public.remove_commitment_member(challenge_ref uuid, member uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  room public.group_challenges;
  removed boolean;
  rank_me integer;
  rank_target integer;
begin
  if me is null or member = me or not init_authorization.is_commitment_admin(challenge_ref) then return false; end if;
  select * into room from public.group_challenges c where c.id = challenge_ref;
  if room.circle_id is not null then
    select case when ci.owner_id = me then 3 when exists (select 1 from public.circle_members x where x.circle_id = ci.id and x.user_id = me and x.role in ('owner', 'admin')) then 2 else 1 end,
           case when ci.owner_id = member then 3 when exists (select 1 from public.circle_members x where x.circle_id = ci.id and x.user_id = member and x.role in ('owner', 'admin')) then 2 else 1 end
    into rank_me, rank_target from public.circles ci where ci.id = room.circle_id;
    if exists (select 1 from public.circle_members x where x.circle_id = room.circle_id and x.user_id = me and x.role = 'owner') then rank_me := 3; end if;
    if exists (select 1 from public.circle_members x where x.circle_id = room.circle_id and x.user_id = member and x.role = 'owner') then rank_target := 3; end if;
  else
    rank_me := 3;
    rank_target := case when room.creator_id = member then 3 else 1 end;
  end if;
  if rank_me <= rank_target then return false; end if;
  update public.challenge_members m
  set state = 'removed', left_at = coalesce(m.left_at, now()), removed_by = me,
      exit_day = coalesce(m.exit_day, init_authorization.local_today(m.time_zone)),
      pauses = init_authorization.close_open_pauses(m.pauses, coalesce(m.exit_day, init_authorization.local_today(m.time_zone)))
  where m.challenge_id = challenge_ref and m.user_id = member and m.state <> 'removed';
  removed := found;
  if removed then
    update public.challenge_invitations set status = 'withdrawn', updated_at = now()
    where challenge_id = challenge_ref and invitee_id = member and status in ('pending', 'accepted');
  end if;
  return removed;
end;
$$;

-- 7. M6: creating a commitment -------------------------------------------------------------------------------------

create or replace function public.create_group_commitment(
  commitment_id uuid, commitment_title text, commitment_detail text, commitment_mode text, metric_source text, metric_tags text[],
  metric_categories text[], commitment_circle uuid, shared_target numeric, period text, daily numeric, rest_days integer,
  first_day date, last_day date, member_zone text, member_sharing text, member_consent boolean, member_target numeric
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  mode_kind text;
  class text;
begin
  if me is null then return false; end if;
  mode_kind := case commitment_mode when 'together' then 'collective' when 'sideBySide' then 'parallel' when 'competitive' then 'competitive' end;
  if mode_kind is null or period not in ('overall', 'weekly') or member_sharing not in ('completion_only', 'amount') then return false; end if;
  if commitment_circle is not null and not public.is_circle_admin(commitment_circle) then return false; end if;
  if not init_authorization.valid_time_zone(member_zone) then return false; end if;
  if first_day is null or last_day is null or last_day < first_day or last_day - first_day >= 360 then return false; end if;
  if mode_kind = 'collective' and coalesce(shared_target, 0) <= 0 then return false; end if;
  class := init_authorization.metric_sharing(metric_source, coalesce(metric_tags, '{}'), coalesce(metric_categories, '{}'));
  -- Ranking needs a source the server itself classifies as rankable. An absent source says nothing about the
  -- measurement, and free text (title, categories) can't be classified here, so it never qualifies.
  if mode_kind = 'competitive' and (
       class <> 'competitive_eligible'
       or metric_source is null
       or not (metric_source like 'healthkit.workouts.%'
               or exists (select 1 from public.tracking_source_classes t where t.source = metric_source and t.sharing = 'competitive_eligible'))
     ) then
    raise exception 'ranking is refused for this metric' using errcode = '23514';
  end if;
  insert into public.group_challenges (
    id, creator_id, circle_id, title, detail, kind, measure, target, categories, starts_at, ends_at,
    metric_source, sensitive_tags, target_period, daily_target, rest_days_per_week, start_day, end_day)
  values (
    commitment_id, me, commitment_circle, btrim(commitment_title), coalesce(commitment_detail, ''), mode_kind, '{"commitment":{}}'::jsonb,
    case when mode_kind = 'collective' then shared_target else 0 end, coalesce(metric_categories, '{}'),
    first_day::timestamp at time zone 'Etc/GMT-14', (last_day + 1)::timestamp at time zone 'Etc/GMT+12',
    metric_source, coalesce(metric_tags, '{}'), period, coalesce(daily, 1), coalesce(rest_days, 1), first_day, last_day)
  on conflict (id) do nothing;
  if not found then
    return exists (select 1 from public.group_challenges c where c.id = commitment_id and c.creator_id = me);
  end if;
  insert into public.challenge_members (challenge_id, user_id, time_zone, sharing_detail, competitive_consent, individual_target)
  values (commitment_id, me, member_zone,
    case when class = 'personal_only' then 'completion_only' when member_consent and mode_kind = 'competitive' then 'amount' else member_sharing end,
    coalesce(member_consent, false) and mode_kind = 'competitive', member_target);
  return true;
end;
$$;

-- 8. M1: legacy challenges, achievements ---------------------------------------------------------------------------

-- A challenge can't be backdated (that is how a "finished" challenge was forged); a little slack covers clock skew.
create or replace function public.create_group_challenge(
  challenge_id uuid, challenge_title text, challenge_detail text, challenge_kind text, challenge_measure jsonb,
  challenge_target numeric, challenge_categories text[], challenge_circle uuid, starts timestamptz, ends timestamptz
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null or starts is null or ends is null or starts < now() - interval '5 minutes' then
    return false;
  end if;
  if challenge_circle is not null and not public.is_circle_member(challenge_circle) then
    return false;
  end if;
  insert into public.group_challenges (id, creator_id, circle_id, title, detail, kind, measure, target, categories, starts_at, ends_at)
  values (challenge_id, me, challenge_circle, btrim(challenge_title), coalesce(challenge_detail, ''), challenge_kind,
    challenge_measure, coalesce(challenge_target, 0), coalesce(challenge_categories, '{}'), starts, ends)
  on conflict (id) do nothing;
  if not found then
    return exists (select 1 from public.group_challenges c where c.id = challenge_id and c.creator_id = me);
  end if;
  insert into public.challenge_members (challenge_id, user_id) values (challenge_id, me);
  return true;
end;
$$;

create or replace function init_authorization.supports_achievement(achievement text)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  case achievement
    when 'first-circle' then
      return exists (select 1 from public.circle_members m where m.user_id = me);
    when 'first-pod' then
      return exists (select 1 from public.circles c where c.owner_id = me);
    when 'day-one-crew' then
      return exists (
        select 1 from public.circles c
        left join public.circle_members m on m.circle_id = c.id and m.user_id = me
        where c.owner_id = me or m.created_at <= c.created_at + interval '5 minutes'
      );
    when 'pod-power' then
      -- A collective challenge at least two people contributed to, whose shared target was reached.
      return exists (
        select 1 from public.group_challenges g
        where g.kind = 'collective' and init_authorization.challenge_finished_with_others(g.id, me, true)
      );
    when 'challenge-finisher' then
      -- Took part with something to show, with at least one other contributor, and it ended or reached its target.
      return exists (
        select 1 from public.group_challenges g
        join public.challenge_members cm on cm.challenge_id = g.id and cm.user_id = me
        where init_authorization.challenge_finished_with_others(g.id, me, false)
      );
    else
      return false;
  end case;
end;
$$;

-- Seasonal and day-one achievements can only be unlocked inside their window (a week of grace after it closes, for a
-- device that was offline, and only for a moment inside the window). The moment is clamped into the window.
create or replace function public.submit_achievement_unlock(
  achievement text, key text, unlocked timestamptz, unlock_visibility text, version integer
)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  def public.achievement_definitions;
  existing public.user_achievements;
  moment timestamptz;
  floor_time timestamptz := timestamptz '2026-01-01';
  ceiling_time timestamptz := now();
  is_verified boolean := false;
begin
  if me is null or achievement is null or key is distinct from 'unlock:' || achievement
     or unlock_visibility is null or unlock_visibility not in ('private', 'friends', 'circles') then
    return 'rejected';
  end if;
  select * into def from public.achievement_definitions d where d.id = achievement;
  if not found then
    return 'rejected';
  end if;
  if def.window_start is not null then
    if now() < def.window_start or now() >= def.window_end + interval '7 days'
       or (now() >= def.window_end and coalesce(unlocked, now()) >= def.window_end) then
      return 'rejected';
    end if;
    floor_time := greatest(floor_time, def.window_start);
    ceiling_time := least(ceiling_time, def.window_end - interval '1 microsecond');
  end if;
  if def.server_eligible then
    if not init_authorization.supports_achievement(achievement) then
      return 'rejected';
    end if;
    is_verified := true;
  end if;
  moment := least(greatest(coalesce(unlocked, now()), floor_time), ceiling_time);

  select * into existing from public.user_achievements u where u.user_id = me and u.achievement_id = achievement;
  if found then
    update public.user_achievements
    set unlocked_at = least(existing.unlocked_at, moment),
        visibility = unlock_visibility,
        verified = existing.verified or is_verified
    where id = existing.id;
    return 'already';
  end if;
  insert into public.user_achievements (user_id, achievement_id, unlocked_at, definition_version, visibility, idempotency_key, verified)
  values (me, achievement, moment, greatest(coalesce(version, 1), 1), unlock_visibility, key, is_verified)
  on conflict (user_id, achievement_id) do nothing;
  return 'accepted';
end;
$$;

create or replace function public.record_achievement_events(events jsonb)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  item jsonb;
  event_kind text;
  event_key text;
  subject uuid;
  moment timestamptz;
  added integer := 0;
  inserted integer;
begin
  if me is null or events is null or jsonb_typeof(events) <> 'array' or jsonb_array_length(events) > 50 then
    return 0;
  end if;
  for item in select * from jsonb_array_elements(events) loop
    begin
      event_kind := item ->> 'kind';
      event_key := item ->> 'key';
      subject := (item ->> 'subject')::uuid;
      moment := least((item ->> 'occurred_at')::timestamptz, now());
    exception when others then
      continue;
    end;
    if event_key is null or event_kind is null or subject is null or moment is null then
      continue;
    end if;
    if event_kind = 'circle_joined' and not exists (
         select 1 from public.circle_members m where m.circle_id = subject and m.user_id = me) then
      continue;
    elsif event_kind = 'circle_created' and not exists (
         select 1 from public.circles c where c.id = subject and c.owner_id = me) then
      continue;
    elsif event_kind = 'challenge_completed' and not init_authorization.challenge_finished_with_others(subject, me, false) then
      continue;
    elsif event_kind not in ('circle_joined', 'circle_created', 'challenge_completed') then
      continue;
    end if;
    insert into public.achievement_events (user_id, idempotency_key, kind, subject_id, occurred_at)
    values (me, event_key, event_kind, subject, moment)
    on conflict (user_id, idempotency_key) do nothing;
    get diagnostics inserted = row_count;
    added := added + inserted;
  end loop;
  return added;
end;
$$;

-- L9: a claim that loses a race to a concurrent one is 'already', not 'granted'.
create or replace function public.claim_reward(reward text, grant_key text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  def public.reward_definitions;
  held public.user_achievements;
  achievement public.achievement_definitions;
  expected_key text;
  inserted integer;
begin
  if me is null or reward is null or grant_key is null then
    return 'rejected';
  end if;
  select * into def from public.reward_definitions d where d.id = reward;
  if not found then
    return 'rejected';
  end if;
  expected_key := 'grant:' || def.id || ':' || def.source_type || ':' || def.source_ref;
  if grant_key is distinct from expected_key then
    return 'rejected';
  end if;
  if def.source_type <> 'achievement' then
    return 'rejected';
  end if;
  if exists (select 1 from public.cosmetic_inventory i where i.user_id = me and i.cosmetic_ref = def.id) then
    return 'already';
  end if;
  select * into achievement from public.achievement_definitions a where a.id = def.source_ref;
  if not found or achievement.reward_id is distinct from def.id then
    return 'rejected';
  end if;
  select * into held from public.user_achievements u where u.user_id = me and u.achievement_id = def.source_ref;
  if not found then
    return 'rejected';
  end if;
  if achievement.server_eligible and not held.verified then
    return 'rejected';
  end if;
  insert into public.cosmetic_inventory (user_id, cosmetic_ref, source_type, source_ref, grant_key, verified)
  values (me, def.id, def.source_type, def.source_ref, grant_key, true)
  on conflict do nothing;
  get diagnostics inserted = row_count;
  if inserted = 0 then
    return 'already';
  end if;
  insert into public.reward_grants (user_id, grant_key, cosmetic_ref, source_type, source_ref, basis_achievement)
  values (me, grant_key, def.id, def.source_type, def.source_ref, def.source_ref)
  on conflict do nothing;
  return 'granted';
end;
$$;

-- 9. M4 / M5: the circle feed --------------------------------------------------------------------------------------

alter table public.circle_activity_events
  add column publisher_id uuid references public.profiles (id) on delete set null;
update public.circle_activity_events set publisher_id = actor_id where actor_id is not null;

-- Circle-wide events are one per (circle, server-built key); personal ones are one per publisher and key, so one
-- member's key can never shadow another's.
alter table public.circle_activity_events drop constraint circle_activity_events_idempotency;
create unique index circle_activity_events_wide_key on public.circle_activity_events (circle_id, idempotency_key)
  where kind in ('milestone_reached', 'challenge_started', 'challenge_completed');
create unique index circle_activity_events_personal_key on public.circle_activity_events (circle_id, publisher_id, idempotency_key)
  where kind not in ('milestone_reached', 'challenge_started', 'challenge_completed');

drop policy "circle events: members, never blocked actors" on public.circle_activity_events;
create policy "circle events: members, never blocked actors" on public.circle_activity_events for select to authenticated
  using (
    public.is_circle_member(circle_id)
    and (
      (actor_id is null and kind in ('milestone_reached', 'challenge_started', 'challenge_completed'))
      or (actor_id is not null and not init_authorization.is_blocked_with(actor_id))
    )
  );

-- An account's personal events go with it (their keys and titles name it); circle-wide ones keep no publisher.
create function public.delete_personal_circle_events()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  delete from public.circle_activity_events
  where actor_id = old.id
     or (publisher_id = old.id and kind not in ('milestone_reached', 'challenge_started', 'challenge_completed'));
  return old;
end;
$$;
revoke execute on function public.delete_personal_circle_events() from public, anon, authenticated;
create trigger delete_personal_circle_events
  before delete on public.profiles
  for each row execute function public.delete_personal_circle_events();

-- Circle-wide kinds are claims about a commitment, so the server checks them and builds their key and title:
--   challenge_started   the commitment's creator or a circle admin, once it has begun;
--   challenge_completed the shared target was met, or the last day has passed in every zone (not an admin ending it);
--   milestone_reached   a together commitment whose server total has reached that share of its target.
-- Personal kinds are about the caller and may carry the client's key and title. Everyone is capped per UTC day.
create or replace function public.publish_circle_activity(
  event_id uuid, circle uuid, event_kind text, event_key text, event_commitment uuid, event_title text,
  event_milestone integer, event_achievement text, event_occurred timestamptz
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  about_circle boolean := event_kind in ('milestone_reached', 'challenge_started', 'challenge_completed');
  opted_out boolean;
  room public.group_challenges;
  key_value text := event_key;
  title_value text := nullif(left(btrim(coalesce(event_title, '')), 80), '');
  milestone_value smallint;
  commitment_value uuid;
begin
  if me is null or not public.is_circle_member(circle) then return false; end if;
  if event_kind not in ('member_completed_commitment', 'milestone_reached', 'challenge_started', 'challenge_completed',
      'achievement_unlocked', 'focus_session_completed', 'member_joined') then
    return false;
  end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  if (select count(*) from public.circle_activity_events e
      where e.publisher_id = me and (e.created_at at time zone 'utc')::date = (now() at time zone 'utc')::date) >= 30 then
    return false;
  end if;
  if about_circle then
    select * into room from public.group_challenges c
    where c.id = event_commitment and c.circle_id = circle and c.start_day is not null;
    if not found or not init_authorization.can_see_challenge(room.id) then return false; end if;
    commitment_value := room.id;
    title_value := left(room.title, 80);
    if event_kind = 'challenge_started' then
      if not (room.creator_id = me or public.is_circle_admin(circle)) or now() < room.starts_at then return false; end if;
      key_value := 'challenge_started:' || room.id;
    elsif event_kind = 'challenge_completed' then
      if not (room.completed_at is not null
              or (room.ended_at is null and now() >= ((room.end_day + 1)::timestamp at time zone 'Etc/GMT+12'))) then
        return false;
      end if;
      key_value := 'challenge_completed:' || room.id;
    else
      if event_milestone not in (25, 50, 75, 100) or room.kind <> 'collective' or room.target <= 0
         or init_authorization.commitment_total_for(room.id, null, false) * 100 < event_milestone * room.target then
        return false;
      end if;
      milestone_value := event_milestone;
      key_value := 'milestone_reached:' || room.id || ':' || event_milestone;
    end if;
  else
    select coalesce(event_kind = any (p.unshared_kinds), false) into opted_out
    from public.circle_notification_preferences p where p.user_id = me and p.circle_id = circle;
    if coalesce(opted_out, false) then return false; end if;
    commitment_value := (select c.id from public.group_challenges c
                         where c.id = event_commitment and c.circle_id = circle and init_authorization.can_see_challenge(c.id));
  end if;
  if key_value is null or char_length(key_value) not between 1 and 200 then return false; end if;
  insert into public.circle_activity_events (
    id, circle_id, kind, actor_id, publisher_id, idempotency_key, occurred_at, commitment_id, title, milestone_percent, achievement_id)
  values (
    event_id, circle, event_kind, case when about_circle then null else me end, me, key_value,
    least(coalesce(event_occurred, now()), now()), commitment_value, title_value, milestone_value, left(event_achievement, 64))
  on conflict do nothing;
  return found;
end;
$$;

-- 10. L5: caps that hold under concurrency --------------------------------------------------------------------------

create or replace function public.react_to_event(event_ref uuid, reaction_kind text, turned_on boolean)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  ev public.circle_activity_events;
begin
  select * into ev from public.circle_activity_events e where e.id = event_ref;
  if me is null or not found or not public.is_circle_member(ev.circle_id) or reaction_kind not in ('cheer', 'heart', 'fire', 'clap', 'strong') then
    return false;
  end if;
  if ev.actor_id is not null and (ev.actor_id = me or init_authorization.is_blocked_with(ev.actor_id)) then return false; end if;
  if not turned_on then
    delete from public.circle_event_reactions where event_id = event_ref and user_id = me and kind = reaction_kind;
    return true;
  end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  if (select count(*) from public.circle_event_reactions x
      where x.user_id = me and (x.created_at at time zone 'utc')::date = (now() at time zone 'utc')::date) >= 40 then
    return false;
  end if;
  insert into public.circle_event_reactions (event_id, user_id, kind) values (event_ref, me, reaction_kind) on conflict do nothing;
  return true;
end;
$$;

create or replace function public.send_encouragement(for_circle uuid, recipient uuid, for_commitment uuid, preset_name text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null or recipient = me or not public.is_circle_member(for_circle) then return false; end if;
  if not exists (select 1 from public.circle_members m where m.circle_id = for_circle and m.user_id = recipient) then return false; end if;
  if init_authorization.is_blocked_with(recipient) then return false; end if;
  if preset_name not in ('you_got_this', 'proud_of_you', 'keep_going', 'here', 'lets_do_it_together') then return false; end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  if (select count(*) from public.circle_encouragements e
      where e.sender_id = me and e.sent_day = (now() at time zone 'utc')::date) >= 5 then
    return false;
  end if;
  insert into public.circle_encouragements (circle_id, sender_id, recipient_id, commitment_id, preset)
  values (for_circle, me, recipient,
    (select c.id from public.group_challenges c where c.id = for_commitment and c.circle_id = for_circle), preset_name)
  on conflict do nothing;
  return found;
end;
$$;
