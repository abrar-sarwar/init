-- 0016_group_commitments.sql
-- Group commitments (ADR 0017): a commitment IS a group challenge (0012), extended with a metric,
-- per-member participation, derived daily contributions, and a circle activity feed with reactions,
-- encouragement, preferences and unread counts. Additive; not applied to any hosted database.
--
-- Rules the server enforces (InItCore.GroupCommitment / CommitmentPolicy / TrackingRegistry mirror them):
-- * Membership and roles come from circle_members and challenge_members, never from the client.
-- * A metric's sharing class is DERIVED here from `tracking_source_classes` and the sensitive tags; the
--   client cannot claim a friendlier class. personal_only metrics accept done-or-not ticks only.
-- * Ranking (competitive) is refused for personal_only and collective_only metrics, for any sensitive
--   tag (weight loss, calorie restriction, sleep, fasting, body composition) and sensitive categories.
-- * Only consenting members contribute to a competitive commitment, and consent implies sharing amounts.
-- * Contributions are one derived summary per member per local day: no raw samples, no raw timestamps.
-- * Other members' amounts are withheld from members who share completion only. Totals still count them.
-- * Blocked people are filtered in both directions; a member who asked not to be named is pseudonymous.
-- * Admin actions (invite, remove, end) need circle owner/admin, or the creator when there is no circle.
-- * Account deletion cascades; feed events keep their text but lose their actor (and personal events vanish).
-- * recorded_at / created_at are server time. Nothing the client says about time is trusted.

-- 1. Metric classes ---------------------------------------------------------------------------------

create table public.tracking_source_classes (
  source text primary key,
  sharing text not null check (sharing in ('personal_only', 'collective_only', 'competitive_eligible'))
);

-- Mirrors InItCore.TrackingRegistry.sharing(of:). A schema contract test compares the two.
insert into public.tracking_source_classes (source, sharing) values
  ('healthkit.steps', 'competitive_eligible'),
  ('healthkit.workouts', 'competitive_eligible'),
  ('healthkit.workout-minutes', 'competitive_eligible'),
  ('healthkit.walking-distance', 'competitive_eligible'),
  ('healthkit.flights-climbed', 'competitive_eligible'),
  ('healthkit.cycling-distance', 'competitive_eligible'),
  ('healthkit.swimming-distance', 'competitive_eligible'),
  ('location.gym', 'competitive_eligible'),
  ('healthkit.exercise-minutes', 'collective_only'),
  ('healthkit.mindful-minutes', 'collective_only'),
  ('timer.focus', 'collective_only'),
  ('healthkit.sleep', 'personal_only'),
  ('healthkit.active-energy', 'personal_only'),
  ('healthkit.stand-hours', 'personal_only');

alter table public.tracking_source_classes enable row level security;
revoke all on table public.tracking_source_classes from public, anon, authenticated;
grant select on table public.tracking_source_classes to authenticated;
create policy "tracking source classes: readable by signed-in people"
  on public.tracking_source_classes for select to authenticated using (true);

-- The class of a metric. Unknown sources are personal_only: safe until someone decides otherwise.
create function init_authorization.metric_sharing(source text, tags text[], categories text[])
returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  base text;
begin
  if coalesce(cardinality(tags), 0) > 0 or 'sleep' = any (coalesce(categories, '{}')) then
    return 'personal_only';
  end if;
  if source is null then
    base := 'competitive_eligible';
  elsif source like 'healthkit.workouts.%' then
    base := 'competitive_eligible';
  else
    select c.sharing into base from public.tracking_source_classes c where c.source = metric_sharing.source;
    base := coalesce(base, 'personal_only');
  end if;
  if base = 'personal_only' then
    return base;
  end if;
  if coalesce(categories, '{}') && array['finance', 'habit_reduction', 'wellness', 'recovery', 'sleep'] then
    return 'collective_only';
  end if;
  return base;
end;
$$;
revoke execute on function init_authorization.metric_sharing(text, text[], text[]) from public, anon, authenticated;
grant execute on function init_authorization.metric_sharing(text, text[], text[]) to authenticated;

-- 2. Commitments: extend group_challenges ---------------------------------------------------------------

alter table public.group_challenges
  add column metric_source text,
  add column sensitive_tags text[] not null default '{}'
    check (sensitive_tags <@ array['weight_loss', 'body_composition', 'calorie_restriction', 'fasting', 'sleep']),
  add column metric_sharing text not null default 'competitive_eligible'
    check (metric_sharing in ('personal_only', 'collective_only', 'competitive_eligible')),
  add column target_period text not null default 'overall' check (target_period in ('overall', 'weekly')),
  add column daily_target numeric not null default 1 check (daily_target > 0 and daily_target <= 10000000),
  add column rest_days_per_week smallint not null default 1 check (rest_days_per_week between 0 and 6),
  add column start_day date,
  add column end_day date,
  add column completed_at timestamptz,
  add column ended_at timestamptz,
  add constraint group_challenges_days check (
    (start_day is null) = (end_day is null) and (start_day is null or (end_day >= start_day and end_day - start_day < 360))
  );

-- The class is always worked out here; ranking on anything but competitive_eligible is refused outright.
create function public.group_challenges_guard()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  new.metric_sharing := init_authorization.metric_sharing(new.metric_source, new.sensitive_tags, new.categories);
  if new.kind = 'competitive' and new.metric_sharing <> 'competitive_eligible' then
    raise exception 'ranking is refused for this metric' using errcode = '23514';
  end if;
  if tg_op = 'UPDATE' then
    -- Completed is final: once set it never moves or clears.
    if old.completed_at is not null then
      new.completed_at := old.completed_at;
    end if;
    if old.ended_at is not null then
      new.ended_at := old.ended_at;
    end if;
    -- What a commitment measures and how it adds up can't change under people's feet.
    if new.kind <> old.kind or new.metric_source is distinct from old.metric_source or new.sensitive_tags <> old.sensitive_tags then
      raise exception 'a commitment''s mode and metric are fixed' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;
revoke execute on function public.group_challenges_guard() from public, anon, authenticated;
create trigger group_challenges_guard
  before insert or update on public.group_challenges
  for each row execute function public.group_challenges_guard();

-- Circle members can see their circle's commitments (before: creator, members and invitees only).
create or replace function init_authorization.can_see_challenge(challenge_ref uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.group_challenges c
    where c.id = challenge_ref and (
      c.creator_id = (select auth.uid())
      or exists (select 1 from public.challenge_members m where m.challenge_id = c.id and m.user_id = (select auth.uid()))
      or exists (select 1 from public.challenge_invitations i
                 where i.challenge_id = c.id and i.invitee_id = (select auth.uid()) and i.status in ('pending', 'accepted'))
      or (c.circle_id is not null and public.is_circle_member(c.circle_id))
    )
    and not init_authorization.is_blocked_with(c.creator_id)
  );
$$;

-- Admin of a commitment: circle owner/admin, or its creator when it has no circle.
create function init_authorization.is_commitment_admin(challenge_ref uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.group_challenges c
    where c.id = challenge_ref and (
      (c.circle_id is not null and public.is_circle_admin(c.circle_id))
      or (c.circle_id is null and c.creator_id = (select auth.uid()))
    )
  );
$$;
revoke execute on function init_authorization.is_commitment_admin(uuid) from public, anon, authenticated;
grant execute on function init_authorization.is_commitment_admin(uuid) to authenticated;

-- 3. Participation: extend challenge_members -------------------------------------------------------------

alter table public.challenge_members
  add column state text not null default 'joined' check (state in ('joined', 'paused', 'left', 'removed')),
  add column time_zone text not null default 'UTC',
  add column sharing_detail text not null default 'completion_only' check (sharing_detail in ('completion_only', 'amount')),
  add column competitive_consent boolean not null default false,
  add column individual_target numeric check (individual_target is null or (individual_target > 0 and individual_target <= 10000000)),
  add column hides_name boolean not null default false,
  add column pauses jsonb not null default '[]' check (jsonb_typeof(pauses) = 'array' and octet_length(pauses::text) <= 4096),
  add column exit_day date,
  add column removed_by uuid references public.profiles (id) on delete set null;

update public.challenge_members set state = 'left' where left_at is not null;
alter table public.challenge_members
  add constraint challenge_members_state_matches_left check ((state in ('left', 'removed')) = (left_at is not null));

create table public.commitment_rest_days (
  challenge_id uuid not null references public.group_challenges (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  day date not null,
  primary key (challenge_id, user_id, day)
);

-- One derived summary per member per local day. `value` is the day's total in the commitment's unit
-- (zero for personal-only metrics, which carry a tick only). Never a raw sample.
create table public.commitment_contributions (
  challenge_id uuid not null references public.group_challenges (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  day date not null,
  idempotency_key text not null,
  value numeric not null default 0 check (value >= 0 and value <= 10000000),
  completed boolean not null default false,
  recorded_at timestamptz not null default now(),
  primary key (challenge_id, user_id, day),
  constraint commitment_contributions_idempotency unique (challenge_id, user_id, idempotency_key)
);
create index commitment_contributions_by_day on public.commitment_contributions (challenge_id, day);
create index commitment_contributions_by_user on public.commitment_contributions (user_id);
create index challenge_members_by_user on public.challenge_members (user_id) where left_at is null;
create index group_challenges_by_circle on public.group_challenges (circle_id, start_day desc) where circle_id is not null;

-- 4. Circle activity ---------------------------------------------------------------------------------------

-- Deliberately has no column for an amount, a measurement or a health value.
create table public.circle_activity_events (
  id uuid primary key,
  circle_id uuid not null references public.circles (id) on delete cascade,
  kind text not null check (kind in (
    'member_completed_commitment', 'milestone_reached', 'challenge_started', 'challenge_completed',
    'achievement_unlocked', 'focus_session_completed', 'member_joined')),
  -- Set null (not deleted) when the account goes: circle-wide events survive, personal ones are hidden.
  actor_id uuid references public.profiles (id) on delete set null,
  idempotency_key text not null check (char_length(idempotency_key) between 1 and 200),
  occurred_at timestamptz not null,
  commitment_id uuid references public.group_challenges (id) on delete set null,
  title text check (title is null or char_length(title) <= 80),
  milestone_percent smallint check (milestone_percent in (25, 50, 75, 100)),
  achievement_id text check (achievement_id is null or char_length(achievement_id) <= 64),
  created_at timestamptz not null default now(),
  constraint circle_activity_events_idempotency unique (circle_id, idempotency_key)
);
create index circle_activity_events_feed on public.circle_activity_events (circle_id, occurred_at desc);

create table public.circle_event_reactions (
  event_id uuid not null references public.circle_activity_events (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null check (kind in ('cheer', 'heart', 'fire', 'clap', 'strong')),
  created_at timestamptz not null default now(),
  constraint circle_event_reactions_one_per_kind unique (event_id, user_id, kind)
);
create index circle_event_reactions_by_user_day on public.circle_event_reactions (user_id, created_at);

create table public.circle_encouragements (
  id uuid primary key default gen_random_uuid(),
  circle_id uuid not null references public.circles (id) on delete cascade,
  sender_id uuid not null references public.profiles (id) on delete cascade,
  recipient_id uuid not null references public.profiles (id) on delete cascade,
  commitment_id uuid references public.group_challenges (id) on delete set null,
  preset text not null check (preset in ('you_got_this', 'proud_of_you', 'keep_going', 'here', 'lets_do_it_together')),
  sent_day date not null default ((now() at time zone 'utc')::date),
  created_at timestamptz not null default now(),
  constraint circle_encouragements_not_self check (sender_id <> recipient_id),
  constraint circle_encouragements_one_per_person_per_day unique (sender_id, recipient_id, sent_day)
);
create index circle_encouragements_inbox on public.circle_encouragements (recipient_id, circle_id, created_at desc);

create table public.circle_notification_preferences (
  user_id uuid not null references public.profiles (id) on delete cascade,
  circle_id uuid not null references public.circles (id) on delete cascade,
  -- Quiet by default.
  level text not null default 'mentions_and_milestones' check (level in ('all', 'mentions_and_milestones', 'muted')),
  hidden_kinds text[] not null default '{}',
  unshared_kinds text[] not null default '{}',
  updated_at timestamptz not null default now(),
  primary key (user_id, circle_id)
);

create table public.circle_read_state (
  user_id uuid not null references public.profiles (id) on delete cascade,
  circle_id uuid not null references public.circles (id) on delete cascade,
  last_read_at timestamptz not null default now(),
  primary key (user_id, circle_id)
);

-- 5. Row level security: tables are read-only, to the caller's own rows; everything else is an RPC --------

alter table public.commitment_rest_days enable row level security;
alter table public.commitment_contributions enable row level security;
alter table public.circle_activity_events enable row level security;
alter table public.circle_event_reactions enable row level security;
alter table public.circle_encouragements enable row level security;
alter table public.circle_notification_preferences enable row level security;
alter table public.circle_read_state enable row level security;

revoke all on table public.commitment_rest_days from public, anon, authenticated;
revoke all on table public.commitment_contributions from public, anon, authenticated;
revoke all on table public.circle_activity_events from public, anon, authenticated;
revoke all on table public.circle_event_reactions from public, anon, authenticated;
revoke all on table public.circle_encouragements from public, anon, authenticated;
revoke all on table public.circle_notification_preferences from public, anon, authenticated;
revoke all on table public.circle_read_state from public, anon, authenticated;
grant select on table public.commitment_rest_days to authenticated;
grant select on table public.commitment_contributions to authenticated;
grant select on table public.circle_activity_events to authenticated;
grant select on table public.circle_event_reactions to authenticated;
grant select on table public.circle_encouragements to authenticated;
grant select on table public.circle_notification_preferences to authenticated;
grant select on table public.circle_read_state to authenticated;

create policy "rest days: own rows" on public.commitment_rest_days for select to authenticated using (user_id = (select auth.uid()));
create policy "commitment contributions: own rows" on public.commitment_contributions for select to authenticated
  using (user_id = (select auth.uid()));
create policy "circle events: members, never blocked actors" on public.circle_activity_events for select to authenticated
  using (public.is_circle_member(circle_id) and (actor_id is null or not init_authorization.is_blocked_with(actor_id)));
create policy "event reactions: own rows" on public.circle_event_reactions for select to authenticated
  using (user_id = (select auth.uid()));
create policy "encouragements: sender and recipient" on public.circle_encouragements for select to authenticated
  using ((sender_id = (select auth.uid()) or recipient_id = (select auth.uid()))
         and not init_authorization.is_blocked_with(case when sender_id = (select auth.uid()) then recipient_id else sender_id end));
create policy "notification preferences: own rows" on public.circle_notification_preferences for select to authenticated
  using (user_id = (select auth.uid()));
create policy "read state: own rows" on public.circle_read_state for select to authenticated
  using (user_id = (select auth.uid()));

-- 6. Commitment API ---------------------------------------------------------------------------------------

create function init_authorization.valid_time_zone(zone text)
returns boolean
language sql stable security definer set search_path = ''
as $$ select exists (select 1 from pg_catalog.pg_timezone_names n where n.name = zone); $$;
revoke execute on function init_authorization.valid_time_zone(text) from public, anon, authenticated;
grant execute on function init_authorization.valid_time_zone(text) to authenticated;

create function public.create_group_commitment(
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
  if mode_kind = 'competitive' and class <> 'competitive_eligible' then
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

-- Admin only: owner/admin of the circle, or the creator of a circle-less commitment.
create function public.invite_to_commitment(challenge_ref uuid, invitees uuid[])
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  room public.group_challenges;
  added integer;
begin
  select * into room from public.group_challenges c where c.id = challenge_ref;
  if not found or not init_authorization.is_commitment_admin(challenge_ref) or room.ended_at is not null or room.ends_at <= now() then
    return 0;
  end if;
  insert into public.challenge_invitations (challenge_id, invitee_id, invited_by)
  select challenge_ref, p.id, me from unnest(coalesce(invitees, '{}')) as p(id)
  where p.id <> me
    and not init_authorization.is_blocked_with(p.id)
    and (
      (room.circle_id is not null and exists (select 1 from public.circle_members m where m.circle_id = room.circle_id and m.user_id = p.id))
      or (room.circle_id is null and exists (
        select 1 from public.friendships f where f.accepted_at is not null
          and ((f.requester_id = me and f.recipient_id = p.id) or (f.recipient_id = me and f.requester_id = p.id))))
    )
    and not exists (select 1 from public.challenge_members m
                    where m.challenge_id = challenge_ref and m.user_id = p.id and m.state in ('joined', 'paused', 'removed'))
  on conflict (challenge_id, invitee_id) do update set status = 'pending', invited_by = excluded.invited_by, updated_at = now()
    where public.challenge_invitations.status in ('declined', 'withdrawn', 'accepted');
  get diagnostics added = row_count;
  return added;
end;
$$;

-- Take part (accepting an invitation, or a circle member joining their own circle's commitment), or come back
-- after leaving. A removed member can't return. Settings are validated, and consent implies sharing amounts.
create function public.join_group_commitment(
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
        competitive_consent = consent, individual_target = member_target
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

create function public.update_commitment_settings(
  challenge_ref uuid, member_zone text, member_sharing text, member_consent boolean, member_target numeric, hide_name boolean
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  room public.group_challenges;
  sharing text := member_sharing;
  consent boolean := coalesce(member_consent, false);
begin
  select * into room from public.group_challenges c where c.id = challenge_ref;
  if me is null or not found then return false; end if;
  if not init_authorization.valid_time_zone(member_zone) or sharing not in ('completion_only', 'amount') then return false; end if;
  if member_target is not null and (member_target <= 0 or member_target > 10000000) then return false; end if;
  consent := consent and room.kind = 'competitive';
  if room.metric_sharing = 'personal_only' then sharing := 'completion_only'; end if;
  if consent then sharing := 'amount'; end if;
  update public.challenge_members
  set time_zone = member_zone, sharing_detail = sharing, competitive_consent = consent, individual_target = member_target,
      hides_name = coalesce(hide_name, hides_name)
  where challenge_id = challenge_ref and user_id = me and state in ('joined', 'paused');
  return found;
end;
$$;

create function public.set_commitment_paused(challenge_ref uuid, paused boolean)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  member public.challenge_members;
  today date;
  spans jsonb;
begin
  select * into member from public.challenge_members m where m.challenge_id = challenge_ref and m.user_id = me;
  if not found or not init_authorization.valid_time_zone(member.time_zone) then return false; end if;
  today := (now() at time zone member.time_zone)::date;
  if paused and member.state = 'joined' then
    update public.challenge_members
    set state = 'paused', pauses = pauses || jsonb_build_array(jsonb_build_object('from', to_char(today, 'YYYY-MM-DD'), 'through', null))
    where challenge_id = challenge_ref and user_id = me;
    return true;
  elsif not paused and member.state = 'paused' then
    -- Close the open span on yesterday; resuming the day it began leaves no paused day at all.
    select coalesce(jsonb_agg(
      case when e.value ->> 'through' is null
        then e.value || jsonb_build_object('through', to_char(today - 1, 'YYYY-MM-DD')) else e.value end), '[]'::jsonb)
    into spans from jsonb_array_elements(member.pauses) as e (value)
    where not (e.value ->> 'through' is null and (e.value ->> 'from')::date >= today);
    update public.challenge_members set state = 'joined', pauses = spans where challenge_id = challenge_ref and user_id = me;
    return true;
  end if;
  return false;
end;
$$;

-- Replaces 0012's: leaving also records the state and the last day expected of the member.
create or replace function public.leave_group_challenge(challenge_ref uuid)
returns boolean
language sql security definer set search_path = ''
as $$
  with changed as (
    update public.challenge_members m
    set state = 'left', left_at = now(),
        exit_day = (now() at time zone case when init_authorization.valid_time_zone(m.time_zone) then m.time_zone else 'UTC' end)::date
    where m.challenge_id = challenge_ref and m.user_id = (select auth.uid()) and m.left_at is null
    returning 1
  )
  select exists (select 1 from changed);
$$;

-- Replaces 0012's: a removed member can never accept their way back in, and joining sets the state.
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

-- Replaces 0012's: personal-only metrics take ticks through record_commitment_contribution only, and a
-- competitive challenge needs the member's consent.
create or replace function public.record_challenge_contribution(challenge_ref uuid, entry uuid, entry_amount numeric, entry_recorded_at timestamptz)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if not init_authorization.is_challenge_member(challenge_ref) then
    return false;
  end if;
  if not exists (
    select 1 from public.group_challenges c
    join public.challenge_members m on m.challenge_id = c.id and m.user_id = me
    where c.id = challenge_ref and entry_recorded_at >= c.starts_at and entry_recorded_at < c.ends_at
      and entry_recorded_at <= now() + interval '5 minutes'
      and c.metric_sharing <> 'personal_only' and c.ended_at is null and c.completed_at is null
      and m.state = 'joined' and (c.kind <> 'competitive' or m.competitive_consent)
  ) then
    return false;
  end if;
  insert into public.challenge_contributions (challenge_id, user_id, entry_id, amount, recorded_at)
  values (challenge_ref, me, entry, entry_amount, entry_recorded_at)
  on conflict (challenge_id, user_id, entry_id) do update
    set amount = excluded.amount, recorded_at = excluded.recorded_at, updated_at = now();
  return true;
end;
$$;

-- Admin only. The member keeps their place in the history (their past contributions stay in totals).
create function public.remove_commitment_member(challenge_ref uuid, member uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  removed boolean;
begin
  if member = me or not init_authorization.is_commitment_admin(challenge_ref) then return false; end if;
  update public.challenge_members m
  set state = 'removed', left_at = coalesce(m.left_at, now()), removed_by = me,
      exit_day = coalesce(m.exit_day, (now() at time zone case when init_authorization.valid_time_zone(m.time_zone) then m.time_zone else 'UTC' end)::date)
  where m.challenge_id = challenge_ref and m.user_id = member and m.state <> 'removed';
  removed := found;
  if removed then
    update public.challenge_invitations set status = 'withdrawn', updated_at = now()
    where challenge_id = challenge_ref and invitee_id = member and status in ('pending', 'accepted');
  end if;
  return removed;
end;
$$;

create function public.end_group_commitment(challenge_ref uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  if not init_authorization.is_commitment_admin(challenge_ref) then return false; end if;
  update public.group_challenges set ended_at = now() where id = challenge_ref and ended_at is null and completed_at is null;
  return found;
end;
$$;

-- Rest days: today or later, inside the dates, no more than the commitment allows in a Monday-to-Sunday week.
create function public.set_commitment_rest_day(challenge_ref uuid, rest_day date, is_rest boolean)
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
  if not found or member.state not in ('joined', 'paused') or room.start_day is null or room.ended_at is not null then return false; end if;
  today := (now() at time zone case when init_authorization.valid_time_zone(member.time_zone) then member.time_zone else 'UTC' end)::date;
  if rest_day < room.start_day or rest_day > room.end_day or rest_day < today then return false; end if;
  if not is_rest then
    delete from public.commitment_rest_days where challenge_id = challenge_ref and user_id = me and day = rest_day;
    return true;
  end if;
  if (select count(*) from public.commitment_rest_days r
      where r.challenge_id = challenge_ref and r.user_id = me and r.day <> rest_day
        and date_trunc('week', r.day::timestamp) = date_trunc('week', rest_day::timestamp)) >= room.rest_days_per_week then
    return false;
  end if;
  insert into public.commitment_rest_days (challenge_id, user_id, day) values (challenge_ref, me, rest_day) on conflict do nothing;
  return true;
end;
$$;

-- The shared total as the server counts it (every member who counted, nobody removed from the rules). Used for
-- completion only; each viewer's own total comes from commitment_total, which also hides their blocks.
create function init_authorization.commitment_total_for(challenge_ref uuid, only_week date, excluding_blocked boolean)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select coalesce(sum(
    case when c.metric_sharing = 'personal_only' then (case when x.completed then 1 else 0 end)
         else x.value end), 0)
  from public.group_challenges c
  join public.challenge_members m on m.challenge_id = c.id
  join public.commitment_contributions x on x.challenge_id = c.id and x.user_id = m.user_id
  where c.id = challenge_ref
    and x.day between c.start_day and c.end_day
    and (m.exit_day is null or x.day <= m.exit_day)
    and (only_week is null or date_trunc('week', x.day::timestamp)::date = only_week)
    and (not excluding_blocked or not init_authorization.is_blocked_with(m.user_id));
$$;
revoke execute on function init_authorization.commitment_total_for(uuid, date, boolean) from public, anon, authenticated;
grant execute on function init_authorization.commitment_total_for(uuid, date, boolean) to authenticated;

-- A member's summary for one of their days. Idempotent per (commitment, member, day): sending it again
-- replaces it. Refused: not joined or paused, outside the dates, after the end in every zone, after an admin
-- ended it or the target was met, a number for a personal-only metric, and a competitive member who never
-- agreed to be ranked.
create function public.record_commitment_contribution(challenge_ref uuid, for_day date, day_value numeric, day_completed boolean)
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
  today := (now() at time zone case when init_authorization.valid_time_zone(member.time_zone) then member.time_zone else 'UTC' end)::date;
  if for_day < room.start_day or for_day > room.end_day or for_day > today then return false; end if;
  if day_value is null or day_value < 0 or day_value > 10000000 then return false; end if;
  if room.metric_sharing = 'personal_only' and day_value <> 0 then return false; end if;
  if room.kind = 'competitive' and not member.competitive_consent then return false; end if;
  insert into public.commitment_contributions (challenge_id, user_id, day, idempotency_key, value, completed, recorded_at)
  values (challenge_ref, me, for_day, challenge_ref::text || '|' || me::text || '|' || to_char(for_day, 'YYYY-MM-DD'),
          day_value, coalesce(day_completed, false), now())
  on conflict (challenge_id, user_id, day) do update
    set value = excluded.value, completed = excluded.completed, recorded_at = excluded.recorded_at;
  -- The moment a shared overall target is first met is stored once and never taken back.
  if room.kind = 'collective' and room.target_period = 'overall' and room.target > 0
     and init_authorization.commitment_total_for(challenge_ref, null, false) >= room.target then
    update public.group_challenges set completed_at = now() where id = challenge_ref and completed_at is null;
  end if;
  return true;
end;
$$;

-- Commitments visible to the caller (their own, their circle's), with where they stand.
create function public.list_group_commitments(for_circle uuid default null)
returns table (id uuid, "creatorID" uuid, "circleID" uuid, title text, mode text, "metricSource" text, "sensitiveTags" text[],
  categories text[], "sharedTarget" numeric, "targetPeriod" text, "dailyTarget" numeric, "restDaysPerWeek" integer,
  "startDay" date, "endDay" date, "completedAt" timestamptz, "endedAt" timestamptz, "createdAt" timestamptz, "myState" text)
language sql stable security definer set search_path = ''
as $$
  select c.id, c.creator_id, c.circle_id, c.title,
    case c.kind when 'collective' then 'together' when 'parallel' then 'sideBySide' else 'competitive' end,
    c.metric_source, c.sensitive_tags, c.categories, c.target, c.target_period, c.daily_target, c.rest_days_per_week::integer,
    c.start_day, c.end_day, c.completed_at, c.ended_at, c.created_at,
    coalesce(
      (select m.state from public.challenge_members m where m.challenge_id = c.id and m.user_id = (select auth.uid())),
      (select 'invited' from public.challenge_invitations i
        where i.challenge_id = c.id and i.invitee_id = (select auth.uid()) and i.status = 'pending'))
  from public.group_challenges c
  where c.start_day is not null
    and (for_circle is null or c.circle_id = for_circle)
    and init_authorization.can_see_challenge(c.id)
    and not exists (select 1 from public.challenge_members m
                    where m.challenge_id = c.id and m.user_id = (select auth.uid()) and m.state = 'removed')
  order by c.start_day desc, c.id;
$$;

-- Who is in it, as the caller may see them. Blocked people are left out. Someone who asked not to be named
-- is returned under a stable pseudonym with no name: the app can still add their days up but cannot say who.
create function public.list_commitment_participants(challenge_ref uuid)
returns table ("userID" uuid, "displayName" text, state text, "timeZone" text, sharing text, "competitiveConsent" boolean,
  "individualTarget" numeric, "joinedAt" timestamptz, "restDays" date[], pauses jsonb, "exitDay" date, "hidesName" boolean)
language sql stable security definer set search_path = ''
as $$
  select
    case when m.hides_name and m.user_id <> (select auth.uid()) then md5(challenge_ref::text || m.user_id::text)::uuid else m.user_id end,
    case when m.hides_name and m.user_id <> (select auth.uid()) then null else p.display_name end,
    m.state, m.time_zone, m.sharing_detail, m.competitive_consent, m.individual_target, m.joined_at,
    coalesce((select array_agg(r.day order by r.day) from public.commitment_rest_days r
              where r.challenge_id = m.challenge_id and r.user_id = m.user_id), '{}'),
    m.pauses, m.exit_day, m.hides_name
  from public.challenge_members m
  join public.public_profiles p on p.id = m.user_id
  where m.challenge_id = challenge_ref
    and init_authorization.can_see_challenge(challenge_ref)
    and (init_authorization.is_challenge_member(challenge_ref) or exists (
      select 1 from public.group_challenges c where c.id = challenge_ref and c.circle_id is not null and public.is_circle_member(c.circle_id)))
  order by m.joined_at, m.user_id;
$$;

-- The days, with other people's amounts withheld unless they chose to share them (or agreed to be ranked).
-- A withheld day still says whether it was kept. Personal-only metrics have no amounts to show.
create function public.list_commitment_contributions(challenge_ref uuid)
returns table ("userID" uuid, day date, value numeric, completed boolean, "recordedAt" timestamptz)
language sql stable security definer set search_path = ''
as $$
  select
    case when m.hides_name and m.user_id <> (select auth.uid()) then md5(challenge_ref::text || m.user_id::text)::uuid else m.user_id end,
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

-- The group's total for the caller: this period only for weekly targets, without anyone blocked with the caller.
create function public.commitment_total(challenge_ref uuid)
returns numeric
language plpgsql stable security definer set search_path = ''
as $$
declare
  room public.group_challenges;
  member public.challenge_members;
  today date;
begin
  select * into room from public.group_challenges c where c.id = challenge_ref;
  if not found or not init_authorization.can_see_challenge(challenge_ref) then return null; end if;
  select * into member from public.challenge_members m where m.challenge_id = challenge_ref and m.user_id = (select auth.uid());
  today := (now() at time zone case when found and init_authorization.valid_time_zone(member.time_zone) then member.time_zone else 'UTC' end)::date;
  return init_authorization.commitment_total_for(
    challenge_ref, case when room.target_period = 'weekly' then date_trunc('week', today::timestamp)::date end, true);
end;
$$;

-- 7. Activity API -----------------------------------------------------------------------------------------

-- Publish one event. Idempotent per (circle, key). Circle-wide kinds carry no actor; the rest are about the
-- caller. A person who chose not to share a kind never has it published. Time is clamped to the server's.
create function public.publish_circle_activity(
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
begin
  if me is null or not public.is_circle_member(circle) then return false; end if;
  if event_kind not in ('member_completed_commitment', 'milestone_reached', 'challenge_started', 'challenge_completed',
      'achievement_unlocked', 'focus_session_completed', 'member_joined') then
    return false;
  end if;
  if not about_circle then
    select coalesce(event_kind = any (p.unshared_kinds), false) into opted_out
    from public.circle_notification_preferences p where p.user_id = me and p.circle_id = circle;
    if coalesce(opted_out, false) then return false; end if;
  end if;
  insert into public.circle_activity_events (
    id, circle_id, kind, actor_id, idempotency_key, occurred_at, commitment_id, title, milestone_percent, achievement_id)
  values (
    event_id, circle, event_kind, case when about_circle then null else me end, event_key,
    least(coalesce(event_occurred, now()), now()),
    (select c.id from public.group_challenges c where c.id = event_commitment and c.circle_id = circle),
    nullif(left(btrim(coalesce(event_title, '')), 80), ''),
    case when event_milestone in (25, 50, 75, 100) then event_milestone end,
    left(event_achievement, 64))
  on conflict do nothing;
  return found;
end;
$$;

create function public.list_circle_activity(for_circle uuid, max_rows integer default 40)
returns table (id uuid, kind text, "actorID" uuid, "actorName" text, "occurredAt" timestamptz, "commitmentID" uuid, title text,
  "milestonePercent" integer, "achievementID" text, "idempotencyKey" text, reactions jsonb, mine text[])
language sql stable security definer set search_path = ''
as $$
  select e.id, e.kind, e.actor_id, p.display_name, e.occurred_at, e.commitment_id, e.title, e.milestone_percent::integer,
    e.achievement_id, e.idempotency_key,
    coalesce((select jsonb_object_agg(r.kind, r.n) from (
      select x.kind, count(*) as n from public.circle_event_reactions x
      where x.event_id = e.id and not init_authorization.is_blocked_with(x.user_id) group by x.kind) r), '{}'::jsonb),
    coalesce((select array_agg(x.kind) from public.circle_event_reactions x
              where x.event_id = e.id and x.user_id = (select auth.uid())), '{}')
  from public.circle_activity_events e
  left join public.public_profiles p on p.id = e.actor_id
  where e.circle_id = for_circle and public.is_circle_member(for_circle)
    and (e.actor_id is null or not init_authorization.is_blocked_with(e.actor_id))
    -- Someone's deleted account leaves no trace of what they personally did.
    and (e.actor_id is not null or e.kind in ('milestone_reached', 'challenge_started', 'challenge_completed'))
    and not exists (select 1 from public.circle_notification_preferences f
                    where f.user_id = (select auth.uid()) and f.circle_id = e.circle_id and e.kind = any (f.hidden_kinds))
  order by e.occurred_at desc, e.id
  limit least(greatest(coalesce(max_rows, 40), 1), 100);
$$;

-- One reaction per person per event per kind (a repeat changes nothing), never on your own event, and at
-- most 40 a day across all circles. Reactions earn nothing.
create function public.react_to_event(event_ref uuid, reaction_kind text, turned_on boolean)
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
  if (select count(*) from public.circle_event_reactions x
      where x.user_id = me and (x.created_at at time zone 'utc')::date = (now() at time zone 'utc')::date) >= 40 then
    return false;
  end if;
  insert into public.circle_event_reactions (event_id, user_id, kind) values (event_ref, me, reaction_kind) on conflict do nothing;
  return true;
end;
$$;

-- A preset kind word to someone in the same circle: not yourself, not someone blocked with you, one per person
-- per day (the unique constraint) and five a day in all.
create function public.send_encouragement(for_circle uuid, recipient uuid, for_commitment uuid, preset_name text)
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

create function public.list_encouragements(for_circle uuid)
returns table (id uuid, "senderID" uuid, "commitmentID" uuid, preset text, "sentAt" timestamptz)
language sql stable security definer set search_path = ''
as $$
  select e.id, e.sender_id, e.commitment_id, e.preset, e.created_at
  from public.circle_encouragements e
  where e.circle_id = for_circle and e.recipient_id = (select auth.uid()) and public.is_circle_member(for_circle)
    and not init_authorization.is_blocked_with(e.sender_id)
  order by e.created_at desc limit 50;
$$;

create function public.get_circle_preferences(for_circle uuid)
returns table (level text, "hiddenKinds" text[], "unsharedKinds" text[])
language sql stable security definer set search_path = ''
as $$
  select coalesce(p.level, 'mentions_and_milestones'), coalesce(p.hidden_kinds, '{}'), coalesce(p.unshared_kinds, '{}')
  from (select 1) as one
  left join public.circle_notification_preferences p on p.user_id = (select auth.uid()) and p.circle_id = for_circle
  where public.is_circle_member(for_circle);
$$;

create function public.set_circle_preferences(for_circle uuid, new_level text, new_hidden text[], new_unshared text[])
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  kinds text[] := array['member_completed_commitment', 'milestone_reached', 'challenge_started', 'challenge_completed',
    'achievement_unlocked', 'focus_session_completed', 'member_joined'];
begin
  if me is null or not public.is_circle_member(for_circle) or new_level not in ('all', 'mentions_and_milestones', 'muted') then return false; end if;
  if not (coalesce(new_hidden, '{}') <@ kinds and coalesce(new_unshared, '{}') <@ kinds) then return false; end if;
  insert into public.circle_notification_preferences (user_id, circle_id, level, hidden_kinds, unshared_kinds)
  values (me, for_circle, new_level, coalesce(new_hidden, '{}'), coalesce(new_unshared, '{}'))
  on conflict (user_id, circle_id) do update
    set level = excluded.level, hidden_kinds = excluded.hidden_kinds, unshared_kinds = excluded.unshared_kinds, updated_at = now();
  return true;
end;
$$;

-- The read mark only moves forward.
create function public.mark_circle_read(for_circle uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null or not public.is_circle_member(for_circle) then return false; end if;
  insert into public.circle_read_state (user_id, circle_id, last_read_at) values (me, for_circle, now())
  on conflict (user_id, circle_id) do update set last_read_at = greatest(public.circle_read_state.last_read_at, excluded.last_read_at);
  return true;
end;
$$;

-- Unread events per circle the caller belongs to: newer than their read mark, by someone else, not by a blocked
-- person, not of a kind they hid.
create function public.circle_unread_counts()
returns table ("circleID" uuid, unread integer)
language sql stable security definer set search_path = ''
as $$
  select m.circle_id, (
    select count(*)::integer from public.circle_activity_events e
    where e.circle_id = m.circle_id
      and (e.actor_id is null or (e.actor_id <> m.user_id and not init_authorization.is_blocked_with(e.actor_id)))
      and (e.actor_id is not null or e.kind in ('milestone_reached', 'challenge_started', 'challenge_completed'))
      and e.occurred_at > coalesce((select s.last_read_at from public.circle_read_state s where s.user_id = m.user_id and s.circle_id = m.circle_id), '-infinity')
      and not exists (select 1 from public.circle_notification_preferences f
                      where f.user_id = m.user_id and f.circle_id = m.circle_id and e.kind = any (f.hidden_kinds))
  )
  from public.circle_members m where m.user_id = (select auth.uid());
$$;

-- 8. Grants ---------------------------------------------------------------------------------------------

revoke execute on function public.create_group_commitment(uuid, text, text, text, text, text[], text[], uuid, numeric, text, numeric, integer, date, date, text, text, boolean, numeric) from public, anon, authenticated;
revoke execute on function public.invite_to_commitment(uuid, uuid[]) from public, anon, authenticated;
revoke execute on function public.join_group_commitment(uuid, text, text, boolean, numeric) from public, anon, authenticated;
revoke execute on function public.update_commitment_settings(uuid, text, text, boolean, numeric, boolean) from public, anon, authenticated;
revoke execute on function public.set_commitment_paused(uuid, boolean) from public, anon, authenticated;
revoke execute on function public.leave_group_challenge(uuid) from public, anon, authenticated;
revoke execute on function public.respond_to_challenge(uuid, boolean) from public, anon, authenticated;
revoke execute on function public.record_challenge_contribution(uuid, uuid, numeric, timestamptz) from public, anon, authenticated;
revoke execute on function public.remove_commitment_member(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.end_group_commitment(uuid) from public, anon, authenticated;
revoke execute on function public.set_commitment_rest_day(uuid, date, boolean) from public, anon, authenticated;
revoke execute on function public.record_commitment_contribution(uuid, date, numeric, boolean) from public, anon, authenticated;
revoke execute on function public.list_group_commitments(uuid) from public, anon, authenticated;
revoke execute on function public.list_commitment_participants(uuid) from public, anon, authenticated;
revoke execute on function public.list_commitment_contributions(uuid) from public, anon, authenticated;
revoke execute on function public.commitment_total(uuid) from public, anon, authenticated;
revoke execute on function public.publish_circle_activity(uuid, uuid, text, text, uuid, text, integer, text, timestamptz) from public, anon, authenticated;
revoke execute on function public.list_circle_activity(uuid, integer) from public, anon, authenticated;
revoke execute on function public.react_to_event(uuid, text, boolean) from public, anon, authenticated;
revoke execute on function public.send_encouragement(uuid, uuid, uuid, text) from public, anon, authenticated;
revoke execute on function public.list_encouragements(uuid) from public, anon, authenticated;
revoke execute on function public.get_circle_preferences(uuid) from public, anon, authenticated;
revoke execute on function public.set_circle_preferences(uuid, text, text[], text[]) from public, anon, authenticated;
revoke execute on function public.mark_circle_read(uuid) from public, anon, authenticated;
revoke execute on function public.circle_unread_counts() from public, anon, authenticated;

grant execute on function public.create_group_commitment(uuid, text, text, text, text, text[], text[], uuid, numeric, text, numeric, integer, date, date, text, text, boolean, numeric) to authenticated;
grant execute on function public.invite_to_commitment(uuid, uuid[]) to authenticated;
grant execute on function public.join_group_commitment(uuid, text, text, boolean, numeric) to authenticated;
grant execute on function public.update_commitment_settings(uuid, text, text, boolean, numeric, boolean) to authenticated;
grant execute on function public.set_commitment_paused(uuid, boolean) to authenticated;
grant execute on function public.leave_group_challenge(uuid) to authenticated;
grant execute on function public.respond_to_challenge(uuid, boolean) to authenticated;
grant execute on function public.record_challenge_contribution(uuid, uuid, numeric, timestamptz) to authenticated;
grant execute on function public.remove_commitment_member(uuid, uuid) to authenticated;
grant execute on function public.end_group_commitment(uuid) to authenticated;
grant execute on function public.set_commitment_rest_day(uuid, date, boolean) to authenticated;
grant execute on function public.record_commitment_contribution(uuid, date, numeric, boolean) to authenticated;
grant execute on function public.list_group_commitments(uuid) to authenticated;
grant execute on function public.list_commitment_participants(uuid) to authenticated;
grant execute on function public.list_commitment_contributions(uuid) to authenticated;
grant execute on function public.commitment_total(uuid) to authenticated;
grant execute on function public.publish_circle_activity(uuid, uuid, text, text, uuid, text, integer, text, timestamptz) to authenticated;
grant execute on function public.list_circle_activity(uuid, integer) to authenticated;
grant execute on function public.react_to_event(uuid, text, boolean) to authenticated;
grant execute on function public.send_encouragement(uuid, uuid, uuid, text) to authenticated;
grant execute on function public.list_encouragements(uuid) to authenticated;
grant execute on function public.get_circle_preferences(uuid) to authenticated;
grant execute on function public.set_circle_preferences(uuid, text, text[], text[]) to authenticated;
grant execute on function public.mark_circle_read(uuid) to authenticated;
grant execute on function public.circle_unread_counts() to authenticated;
