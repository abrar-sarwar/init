-- 0020_achievement_visibility.sql
-- Fixes verified privacy findings after 0019. Additive (create or replace, one new function, upserts); not applied to
-- any hosted database. supabase/tests/privacy_review_batch2.sql reproduces each finding.
--
-- H1  `set_achievement_visibility` changes the visibility of an unlock the caller already holds, whatever its window
--     (`submit_achievement_unlock` refuses a seasonal unlock once its grace week has passed, so it could not narrow one).
--     It only updates: it never creates a row, so a health-derived unlock the server never held stays unknown to it.
-- L5  `tracking_source_classes` gains the rings, the private insights and the per-kind workouts, so the server's class
--     for each source is the app's (`TrackingRegistry.sharing(of:)`). The server default for an unlisted source stays
--     `personal_only`.
-- M8  `create_group_commitment` refuses ranking when the title or detail reads as weight, food or sleep deprivation
--     (a word screen; the app refuses first and tags such a commitment).
-- M9  `publish_circle_activity` takes an `achievement_unlocked` event only for an unlock the caller holds, that is not
--     health-derived and not private; the shown title is the catalog's, not the client's.

-- 1. H1: visibility of a held unlock --------------------------------------------------------------------------------

create function public.set_achievement_visibility(achievement_id text, visibility text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null or achievement_id is null or visibility is null or visibility not in ('private', 'friends', 'circles') then
    return false;
  end if;
  update public.user_achievements u
  set visibility = set_achievement_visibility.visibility
  where u.user_id = me and u.achievement_id = set_achievement_visibility.achievement_id;
  return found;
end;
$$;
revoke execute on function public.set_achievement_visibility(text, text) from public, anon;
grant execute on function public.set_achievement_visibility(text, text) to authenticated;

-- 2. L5: source classes -----------------------------------------------------------------------------------------------

insert into public.tracking_source_classes (source, sharing) values
  ('healthkit.ring-move', 'personal_only'),
  ('healthkit.ring-stand', 'personal_only'),
  ('healthkit.ring-exercise', 'collective_only'),
  ('healthkit.rings-closed', 'collective_only'),
  ('healthkit.insight.resting-heart-rate', 'personal_only'),
  ('healthkit.insight.hrv', 'personal_only'),
  ('healthkit.insight.vo2-max', 'personal_only'),
  ('healthkit.workouts.running', 'competitive_eligible'),
  ('healthkit.workouts.walking', 'competitive_eligible'),
  ('healthkit.workouts.cycling', 'competitive_eligible'),
  ('healthkit.workouts.swimming', 'competitive_eligible'),
  ('healthkit.workouts.strength', 'competitive_eligible'),
  ('healthkit.workouts.yoga', 'competitive_eligible')
on conflict (source) do update set sharing = excluded.sharing;

-- 3. M8: ranking and body-related wording ---------------------------------------------------------------------------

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
  looks_body_related boolean;
begin
  if me is null then return false; end if;
  mode_kind := case commitment_mode when 'together' then 'collective' when 'sideBySide' then 'parallel' when 'competitive' then 'competitive' end;
  if mode_kind is null or period not in ('overall', 'weekly') or member_sharing not in ('completion_only', 'amount') then return false; end if;
  if commitment_circle is not null and not public.is_circle_admin(commitment_circle) then return false; end if;
  if not init_authorization.valid_time_zone(member_zone) then return false; end if;
  if first_day is null or last_day is null or last_day < first_day or last_day - first_day >= 360 then return false; end if;
  if mode_kind = 'collective' and coalesce(shared_target, 0) <= 0 then return false; end if;
  -- A word screen on the free text the server can see (the app makes the same refusal first). It can be wrong in both
  -- directions, so it only ever refuses ranking: weight, food and sleep-deprivation wording is never ranked.
  looks_body_related := (btrim(coalesce(commitment_title, '')) || ' ' || coalesce(commitment_detail, ''))
    ~* '\m(weight|weights|lbs?|kgs?|pounds?|calories?|kcals?|fast|fasting|fasted|diet|dieting|bmi|waist|inches|body fat|sleep deprivation)\M';
  class := init_authorization.metric_sharing(metric_source, coalesce(metric_tags, '{}'), coalesce(metric_categories, '{}'));
  -- Ranking needs a source the server itself classifies as rankable. An absent source says nothing about the
  -- measurement, and free text (title, categories) can't be classified here, so it never qualifies.
  if mode_kind = 'competitive' and (
       looks_body_related
       or class <> 'competitive_eligible'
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

-- 4. M9: achievement events ---------------------------------------------------------------------------------------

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
  unlocked_title text;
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
  if event_kind = 'achievement_unlocked' then
    -- Only an unlock the server holds for this person, that is not health-derived and that they did not keep private.
    select d.title into unlocked_title
    from public.user_achievements u
    join public.achievement_definitions d on d.id = u.achievement_id
    where u.user_id = me and u.achievement_id = event_achievement and u.visibility <> 'private' and not d.health_derived;
    if not found then return false; end if;
    title_value := left(unlocked_title, 80);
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
