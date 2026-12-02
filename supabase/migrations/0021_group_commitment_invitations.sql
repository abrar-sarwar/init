-- 0021_group_commitment_invitations.sql
-- Creating and joining group commitments from the app (ADR 0020). Additive (create or replace, one new function);
-- not applied to any hosted database. supabase/tests/group_commitment_invitations.sql exercises every rule.
--
-- C1  Any circle member may start a together or side-by-side commitment in their circle. A friendly competition
--     still needs a circle owner or admin (0016 and 0019 let only owners and admins start anything).
-- C2  Creating a commitment in a circle invites every other circle member who is not blocked with the creator
--     (a pending `challenge_invitations` row, shown as state 'invited' by `list_group_commitments`). Accepting is
--     `join_group_commitment`, declining is `respond_to_challenge(false)`; both already exist (0016, 0019). An
--     admin can invite a person again later with `invite_to_commitment` (declined, withdrawn and accepted-then-left
--     invitations become pending again; a removed member is never invited and can't rejoin).
-- C3  Starting commitments is capped: five new ones per person per rolling day, so a member can't flood a circle
--     with invitations. A retried create of the same id is never counted twice.
-- C4  `list_my_commitment_invitations` answers "what am I being asked to join, and by whom" for the signed-in person
--     only: never for a blocked creator, a removed member, an ended commitment, or a circle the person has left.
--
-- Unchanged on purpose: ranking refusal, the body-wording screen, who is shown and who is counted (0016, 0019, 0020).

-- 1. C1 + C2 + C3: create ----------------------------------------------------------------------------------------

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
  if commitment_circle is not null then
    -- Members may start the gentle modes; ranking people against each other is an owner or admin's call.
    if not public.is_circle_member(commitment_circle) then return false; end if;
    if mode_kind = 'competitive' and not public.is_circle_admin(commitment_circle) then return false; end if;
  end if;
  if not init_authorization.valid_time_zone(member_zone) then return false; end if;
  if first_day is null or last_day is null or last_day < first_day or last_day - first_day >= 360 then return false; end if;
  if mode_kind = 'collective' and coalesce(shared_target, 0) <= 0 then return false; end if;
  looks_body_related := (btrim(coalesce(commitment_title, '')) || ' ' || coalesce(commitment_detail, ''))
    ~* '\m(weight|weights|lbs?|kgs?|pounds?|calories?|kcals?|fast|fasting|fasted|diet|dieting|bmi|waist|inches|body fat|sleep deprivation)\M';
  class := init_authorization.metric_sharing(metric_source, coalesce(metric_tags, '{}'), coalesce(metric_categories, '{}'));
  if mode_kind = 'competitive' and (
       looks_body_related
       or class <> 'competitive_eligible'
       or metric_source is null
       or not (metric_source like 'healthkit.workouts.%'
               or exists (select 1 from public.tracking_source_classes t where t.source = metric_source and t.sharing = 'competitive_eligible'))
     ) then
    raise exception 'ranking is refused for this metric' using errcode = '23514';
  end if;
  -- A retry of the same id never counts against the cap.
  if not exists (select 1 from public.group_challenges c where c.id = commitment_id)
     and (select count(*) from public.group_challenges c
          where c.creator_id = me and c.start_day is not null and c.created_at > now() - interval '1 day') >= 5 then
    return false;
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
  -- Everyone else in the circle is asked, except people blocked with the creator in either direction.
  if commitment_circle is not null then
    insert into public.challenge_invitations (challenge_id, invitee_id, invited_by)
    select commitment_id, m.user_id, me
    from public.circle_members m
    where m.circle_id = commitment_circle
      and m.user_id <> me
      and not init_authorization.is_blocked_with(m.user_id)
    on conflict (challenge_id, invitee_id) do nothing;
  end if;
  return true;
end;
$$;

-- 2. C4: my open invitations ---------------------------------------------------------------------------------------

create function public.list_my_commitment_invitations()
returns table (id uuid, "invitedByID" uuid, "invitedByName" text)
language sql stable security definer set search_path = ''
as $$
  select i.challenge_id, i.invited_by, p.display_name
  from public.challenge_invitations i
  join public.group_challenges c on c.id = i.challenge_id
  left join public.public_profiles p on p.id = i.invited_by
  where i.invitee_id = (select auth.uid())
    and i.status = 'pending'
    and c.start_day is not null
    and c.ended_at is null and c.completed_at is null and c.ends_at > now()
    and init_authorization.can_see_challenge(c.id)
    and not init_authorization.is_blocked_with(i.invited_by)
    and (c.circle_id is null or public.is_circle_member(c.circle_id))
    and not exists (select 1 from public.challenge_members m
                    where m.challenge_id = c.id and m.user_id = (select auth.uid()) and m.state in ('joined', 'paused', 'removed'))
  order by i.updated_at desc, i.challenge_id;
$$;

revoke execute on function public.create_group_commitment(uuid, text, text, text, text, text[], text[], uuid, numeric, text, numeric, integer, date, date, text, text, boolean, numeric) from public, anon, authenticated;
revoke execute on function public.list_my_commitment_invitations() from public, anon, authenticated;
grant execute on function public.create_group_commitment(uuid, text, text, text, text, text[], text[], uuid, numeric, text, numeric, integer, date, date, text, text, boolean, numeric) to authenticated;
grant execute on function public.list_my_commitment_invitations() to authenticated;
