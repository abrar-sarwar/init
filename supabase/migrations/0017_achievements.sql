-- 0017_achievements.sql
-- Achievements (ADR 0016, InItCore.AchievementDefinition / AchievementUnlock). Additive; not applied
-- to any hosted database. Migration numbers 0015 and 0016 belong to other work.
--
-- * `achievement_definitions` is the catalog, seeded here and readable by every signed-in user.
--   The app ships the same catalog; a contract test pins the two together.
-- * `user_achievements` holds earned unlocks: one per (user, achievement), idempotent on the key
--   `unlock:<id>`, earliest unlock time wins, never removed by the API. Rows are visible to their
--   owner; to accepted friends only when the owner chose `friends`; to people who share a circle
--   only when the owner chose `circles`; never to anyone blocked with the owner, in either direction.
-- * `achievement_events` keeps the social facts the server checks itself (circle joined/created,
--   challenge completed). Unique per (user, idempotency key). Health events are refused by a CHECK:
--   the server never receives raw health values, only an unlock the person chose to send.
-- * `achievement_progress` is an optional progress count, own rows only, never for health-derived ones.
-- * Writes happen only through SECURITY DEFINER functions that validate server-eligible unlocks
--   against real data (circle membership, challenge contributions) instead of trusting the client.
-- * Everything cascades from profiles, so deleting an account deletes its achievements.

create table public.achievement_definitions (
  id text primary key check (id ~ '^[a-z0-9][a-z0-9-]{1,63}$'),
  version integer not null check (version >= 1),
  title text not null check (char_length(btrim(title)) between 1 and 60),
  detail text not null check (char_length(detail) between 1 and 240),
  artwork_id text not null check (artwork_id ~ '^[a-z0-9-]{1,40}$'),
  category text not null check (category in
    ('consistency', 'social', 'activity', 'productivity', 'personal', 'special', 'seasonal', 'circle')),
  rarity text not null check (rarity in ('common', 'uncommon', 'rare', 'epic', 'legendary')),
  target integer not null check (target > 0),
  default_visibility text not null default 'friends' check (default_visibility in ('private', 'friends', 'circles')),
  reward_id text check (reward_id is null or reward_id ~ '^[a-z]+:[a-z0-9-]+$'),
  window_start timestamptz,
  window_end timestamptz,
  -- True when the server can check the unlock against its own data.
  server_eligible boolean not null default false,
  -- True when the inputs are health data: evaluated on the device only.
  health_derived boolean not null default false,
  created_at timestamptz not null default now(),
  constraint achievement_definitions_window check (
    (window_start is null and window_end is null) or (window_start is not null and window_end > window_start)
  ),
  constraint achievement_definitions_health_private check (not health_derived or default_visibility = 'private'),
  constraint achievement_definitions_health_not_server check (not (health_derived and server_eligible))
);

create table public.user_achievements (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  achievement_id text not null references public.achievement_definitions (id),
  unlocked_at timestamptz not null,
  definition_version integer not null check (definition_version >= 1),
  visibility text not null default 'private' check (visibility in ('private', 'friends', 'circles')),
  -- `unlock:<achievement id>`: sending the same unlock twice is one unlock.
  idempotency_key text not null check (idempotency_key = 'unlock:' || achievement_id),
  -- True when the server checked it against its own data; false when the device evaluated it.
  verified boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint user_achievements_unique_unlock unique (user_id, achievement_id),
  constraint user_achievements_unique_key unique (user_id, idempotency_key)
);

create table public.achievement_progress (
  user_id uuid not null references public.profiles (id) on delete cascade,
  achievement_id text not null references public.achievement_definitions (id),
  progress integer not null check (progress >= 0),
  updated_at timestamptz not null default now(),
  primary key (user_id, achievement_id)
);

create table public.achievement_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  idempotency_key text not null check (char_length(idempotency_key) between 3 and 160),
  -- Social facts only. There is deliberately no kind for steps, workouts, distance, flights or mindfulness.
  kind text not null check (kind in ('circle_joined', 'circle_created', 'challenge_completed')),
  subject_id uuid not null,
  occurred_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint achievement_events_unique_key unique (user_id, idempotency_key)
);

create index user_achievements_user_idx on public.user_achievements (user_id, unlocked_at desc);
create index user_achievements_achievement_idx on public.user_achievements (achievement_id);
create index achievement_events_user_idx on public.achievement_events (user_id, occurred_at desc);
create index achievement_events_subject_idx on public.achievement_events (subject_id);

create trigger user_achievements_set_updated_at
  before update on public.user_achievements
  for each row execute function public.set_updated_at();

alter table public.achievement_definitions enable row level security;
alter table public.user_achievements enable row level security;
alter table public.achievement_progress enable row level security;
alter table public.achievement_events enable row level security;

revoke all on table public.achievement_definitions from public, anon, authenticated;
revoke all on table public.user_achievements from public, anon, authenticated;
revoke all on table public.achievement_progress from public, anon, authenticated;
revoke all on table public.achievement_events from public, anon, authenticated;
grant select on table public.achievement_definitions to authenticated;
grant select on table public.user_achievements to authenticated;
grant select on table public.achievement_progress to authenticated;
grant select on table public.achievement_events to authenticated;

-- Who may see an unlock. Kept outside the API schema; answers only about the calling user.
create function init_authorization.can_see_achievement(owner uuid, owner_visibility text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select owner = (select auth.uid())
    or (
      not init_authorization.is_blocked_with(owner)
      and (
        (owner_visibility = 'friends' and exists (
          select 1 from public.friendships f
          where f.accepted_at is not null
            and ((f.requester_id = (select auth.uid()) and f.recipient_id = owner)
              or (f.recipient_id = (select auth.uid()) and f.requester_id = owner))
        ))
        or (owner_visibility = 'circles' and exists (
          select 1 from public.circle_members mine
          join public.circle_members theirs on theirs.circle_id = mine.circle_id
          where mine.user_id = (select auth.uid()) and theirs.user_id = owner
        ))
      )
    );
$$;
revoke execute on function init_authorization.can_see_achievement(uuid, text) from public, anon, authenticated;
grant execute on function init_authorization.can_see_achievement(uuid, text) to authenticated;

create policy "achievement definitions: catalog is public to members"
  on public.achievement_definitions for select to authenticated using (true);
create policy "user achievements: owner and allowed viewers"
  on public.user_achievements for select to authenticated
  using (init_authorization.can_see_achievement(user_id, visibility));
create policy "achievement progress: own rows"
  on public.achievement_progress for select to authenticated using (user_id = (select auth.uid()));
create policy "achievement events: own rows"
  on public.achievement_events for select to authenticated using (user_id = (select auth.uid()));

-- Server checks ------------------------------------------------------------------------------------

-- Whether the caller really has the data an unlock stands for. Only server-eligible (social)
-- achievements are checked; the rule for each mirrors the rule in InItCore.AchievementCatalog.
create function init_authorization.supports_achievement(achievement text)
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
      -- The founder, or someone who became a member within five minutes of the circle's creation.
      return exists (
        select 1 from public.circles c
        left join public.circle_members m on m.circle_id = c.id and m.user_id = me
        where c.owner_id = me or m.created_at <= c.created_at + interval '5 minutes'
      );
    when 'pod-power' then
      -- A collective challenge the caller contributed to, whose shared target has been reached.
      return exists (
        select 1 from public.group_challenges g
        join public.challenge_members cm on cm.challenge_id = g.id and cm.user_id = me
        where g.kind = 'collective' and g.target > 0
          and exists (select 1 from public.challenge_contributions k where k.challenge_id = g.id and k.user_id = me)
          and (select coalesce(sum(k.amount), 0) from public.challenge_contributions k where k.challenge_id = g.id) >= g.target
      );
    when 'challenge-finisher' then
      -- Took part with something to show, and the challenge has ended or its shared target was reached.
      return exists (
        select 1 from public.group_challenges g
        join public.challenge_members cm on cm.challenge_id = g.id and cm.user_id = me
        where exists (select 1 from public.challenge_contributions k where k.challenge_id = g.id and k.user_id = me)
          and (
            g.ends_at <= now()
            or (g.kind = 'collective' and g.target > 0
                and (select coalesce(sum(k.amount), 0) from public.challenge_contributions k where k.challenge_id = g.id) >= g.target)
          )
      );
    else
      return false;
  end case;
end;
$$;
revoke execute on function init_authorization.supports_achievement(text) from public, anon, authenticated;
grant execute on function init_authorization.supports_achievement(text) to authenticated;

-- API ----------------------------------------------------------------------------------------------

-- Records an unlock. Returns 'accepted' (new), 'already' (known; time and visibility updated),
-- or 'rejected' (unknown achievement, wrong key, or the server could not confirm a social unlock).
-- A health-derived unlock is stored as the bare unlock: there is no way to send its inputs.
create function public.submit_achievement_unlock(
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
  if def.server_eligible then
    if not init_authorization.supports_achievement(achievement) then
      return 'rejected';
    end if;
    is_verified := true;
  end if;
  -- Never in the future, never before the service existed.
  moment := least(greatest(coalesce(unlocked, now()), timestamptz '2026-01-01'), now());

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

-- Records the social facts the server can check: membership of a circle, ownership of a circle,
-- and a finished group challenge. Anything else in the array is skipped. Returns how many were new.
create function public.record_achievement_events(events jsonb)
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
    elsif event_kind = 'challenge_completed' and not exists (
         select 1 from public.group_challenges g
         join public.challenge_members cm on cm.challenge_id = g.id and cm.user_id = me
         where g.id = subject
           and exists (select 1 from public.challenge_contributions k where k.challenge_id = g.id and k.user_id = me)
           and (g.ends_at <= now()
                or (g.kind = 'collective' and g.target > 0
                    and (select coalesce(sum(k.amount), 0) from public.challenge_contributions k where k.challenge_id = g.id) >= g.target))) then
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

-- An optional progress count. Never accepted for health-derived achievements: the server does not
-- learn how far along someone is with steps, distance, flights, workouts or mindful minutes.
create function public.report_achievement_progress(achievement text, progress_count integer)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  def public.achievement_definitions;
begin
  if me is null or progress_count is null or progress_count < 0 then
    return false;
  end if;
  select * into def from public.achievement_definitions d where d.id = achievement;
  if not found or def.health_derived then
    return false;
  end if;
  insert into public.achievement_progress (user_id, achievement_id, progress)
  values (me, achievement, least(progress_count, def.target))
  on conflict (user_id, achievement_id) do update
    set progress = greatest(public.achievement_progress.progress, excluded.progress), updated_at = now();
  return true;
end;
$$;

-- The caller's own unlocks, oldest first, in the shape the app decodes.
create function public.list_my_achievements()
returns table ("achievementID" text, "unlockedAt" timestamptz, "definitionVersion" integer, visibility text)
language sql stable security definer set search_path = ''
as $$
  select u.achievement_id, u.unlocked_at, u.definition_version, u.visibility
  from public.user_achievements u
  where u.user_id = (select auth.uid())
  order by u.unlocked_at, u.achievement_id;
$$;

revoke execute on function public.submit_achievement_unlock(text, text, timestamptz, text, integer) from public, anon;
revoke execute on function public.record_achievement_events(jsonb) from public, anon;
revoke execute on function public.report_achievement_progress(text, integer) from public, anon;
revoke execute on function public.list_my_achievements() from public, anon;
grant execute on function public.submit_achievement_unlock(text, text, timestamptz, text, integer) to authenticated;
grant execute on function public.record_achievement_events(jsonb) to authenticated;
grant execute on function public.report_achievement_progress(text, integer) to authenticated;
grant execute on function public.list_my_achievements() to authenticated;

-- Catalog seed (generated from InItCore.AchievementCatalog; AchievementSeedTests keeps them equal) ----
insert into public.achievement_definitions
  (id, version, title, detail, artwork_id, category, rarity, target, default_visibility, reward_id, window_start, window_end, server_eligible, health_derived)
values
  ('first-goal', 1, 'First step', 'Create your first commitment.', 'seedling', 'personal', 'common', 1, 'friends', null, null, null, false, false),
  ('first-commitment', 1, 'Showed up', 'Meet a commitment for the first time.', 'sprout', 'consistency', 'common', 1, 'friends', 'hat:crown', null, null, false, false),
  ('first-focus-session', 1, 'Deep focus', 'Finish a focus session with the timer.', 'hourglass-leaf', 'productivity', 'common', 1, 'friends', 'hat:party', null, null, false, false),
  ('seven-days', 1, 'Seven days in', 'Make progress on seven different days. They don''t need to be in a row.', 'seven-leaves', 'consistency', 'common', 7, 'friends', 'outfit:astronaut', null, null, false, false),
  ('first-circle', 1, 'Found your people', 'Join or start a circle.', 'pod-open', 'circle', 'common', 1, 'friends', 'accessory:sunglasses', null, null, true, false),
  ('first-challenge', 1, 'Game on', 'Join your first challenge.', 'vine-flag', 'social', 'common', 1, 'friends', 'outfit:cowboy', null, null, false, false),
  ('first-contribution', 1, 'Team player', 'Add progress to a shared challenge.', 'pod-hands', 'social', 'common', 1, 'friends', 'accessory:medal', null, null, false, false),
  ('challenge-finisher', 1, 'Finisher', 'See a challenge through to the end.', 'laurel', 'social', 'uncommon', 1, 'friends', 'background:night', null, null, true, false),
  ('first-shared-journey', 1, 'Storyteller', 'Share part of your journey.', 'page-leaf', 'social', 'common', 1, 'friends', null, null, null, false, false),
  ('locked-in', 1, 'Locked In', 'Keep one commitment on seven scheduled days in a row. Rest days don''t break it.', 'vine-ladder', 'consistency', 'uncommon', 7, 'friends', null, null, null, false, false),
  ('unstoppable', 1, 'Unstoppable', 'Keep one commitment on thirty scheduled days in a row.', 'vine-tower', 'consistency', 'rare', 30, 'friends', null, null, null, false, false),
  ('century-club', 1, 'Century Club', 'Complete 100 commitments.', 'pod-hundred', 'consistency', 'rare', 100, 'friends', null, null, null, false, false),
  ('still-growing', 1, 'Still Growing', 'Complete 365 commitments.', 'great-tree', 'consistency', 'legendary', 365, 'friends', null, null, null, false, false),
  ('growing-together', 1, 'Growing Together', 'Complete a commitment you share with a circle.', 'twin-sprouts', 'circle', 'common', 1, 'friends', null, null, null, false, false),
  ('better-together', 1, 'Better Together', 'Complete seven commitments you share with a circle.', 'pod-row', 'circle', 'uncommon', 7, 'friends', null, null, null, false, false),
  ('pod-power', 1, 'Pod Power', 'Complete a collective challenge with your circle.', 'pod-burst', 'circle', 'rare', 1, 'friends', null, null, null, true, false),
  ('day-one-crew', 1, 'Day One Crew', 'Be in a circle from the day it begins.', 'first-seeds', 'circle', 'rare', 1, 'friends', null, null, null, true, false),
  ('first-pod', 1, 'First Pod', 'Start your first circle.', 'pod-single', 'circle', 'common', 1, 'friends', null, null, null, true, false),
  ('the-encourager', 1, 'The Encourager', 'Cheer on friends. Up to five different people a day count.', 'heart-leaf', 'social', 'uncommon', 25, 'friends', null, null, null, false, false),
  ('road-runner', 1, 'Road Runner', 'Walk 100,000 steps in total.', 'boots', 'activity', 'uncommon', 100000, 'private', null, null, null, false, true),
  ('the-long-way', 1, 'The Long Way', 'Cover 100 km on foot.', 'winding-path', 'activity', 'rare', 100000, 'private', null, null, null, false, true),
  ('gym-regular', 1, 'Gym Regular', 'Work out on 50 days, confirmed by your phone or watch.', 'dumbbell-pod', 'activity', 'rare', 50, 'private', null, null, null, false, true),
  ('above-and-beyond', 1, 'Above and Beyond', 'Climb 1,000 flights of stairs.', 'stair-vine', 'activity', 'rare', 1000, 'private', null, null, null, false, true),
  ('at-peace', 1, 'At Peace', 'Spend 100 mindful minutes.', 'lotus', 'personal', 'common', 100, 'private', null, null, null, false, true),
  ('locked-zone', 1, 'Locked Zone', 'Focus for 10 hours in total.', 'hourglass-pod', 'productivity', 'uncommon', 600, 'friends', null, null, null, false, false),
  ('academic-weapon', 1, 'Academic Weapon', 'Focus for 100 hours in total.', 'owl-book', 'productivity', 'epic', 6000, 'friends', null, null, null, false, false),
  ('early-bird', 1, 'Early Bird', 'Complete a commitment before 9 am on 14 different days.', 'sunrise', 'personal', 'uncommon', 14, 'friends', null, null, null, false, false),
  ('comeback-season', 1, 'Comeback Season', 'Come back to a daily commitment after a week away. Restarting counts.', 'return-leaf', 'personal', 'uncommon', 1, 'friends', null, null, null, false, false),
  ('milos-best-friend', 1, 'Milo''s Best Friend', 'Collect eight things for Milo''s wardrobe.', 'milo-badge', 'personal', 'rare', 8, 'friends', null, null, null, false, false),
  ('day-one', 1, 'Day One', 'Be here in the first weeks.', 'first-light', 'special', 'epic', 1, 'friends', null, timestamptz '2026-12-01T00:00:00Z', timestamptz '2027-01-15T00:00:00Z', false, false),
  ('season-winter-2026', 1, 'Winter Sprout', 'Complete 20 commitments this winter (Dec 2026 to Feb 2027).', 'frost-sprout', 'seasonal', 'rare', 20, 'friends', null, timestamptz '2026-12-01T00:00:00Z', timestamptz '2027-03-01T00:00:00Z', false, false),
  ('season-spring-2027', 1, 'Spring Bloom', 'Complete 20 commitments this spring (Mar to May 2027).', 'blossom', 'seasonal', 'rare', 20, 'friends', null, timestamptz '2027-03-01T00:00:00Z', timestamptz '2027-06-01T00:00:00Z', false, false),
  ('season-summer-2027', 1, 'Summer Sprint', 'Complete 20 commitments this summer (Jun to Aug 2027).', 'sun-pod', 'seasonal', 'rare', 20, 'friends', null, timestamptz '2027-06-01T00:00:00Z', timestamptz '2027-09-01T00:00:00Z', false, false),
  ('season-autumn-2027', 1, 'Autumn Harvest', 'Complete 20 commitments this autumn (Sep to Nov 2027).', 'harvest-leaf', 'seasonal', 'rare', 20, 'friends', null, timestamptz '2027-09-01T00:00:00Z', timestamptz '2027-12-01T00:00:00Z', false, false),
  ('year-2027', 1, 'Year of the Garden', 'Complete 200 commitments during 2027.', 'garden-year', 'seasonal', 'epic', 200, 'friends', null, timestamptz '2027-01-01T00:00:00Z', timestamptz '2028-01-01T00:00:00Z', false, false)
on conflict (id) do update set version = excluded.version, title = excluded.title, detail = excluded.detail,
  artwork_id = excluded.artwork_id, category = excluded.category, rarity = excluded.rarity, target = excluded.target,
  default_visibility = excluded.default_visibility, reward_id = excluded.reward_id, window_start = excluded.window_start,
  window_end = excluded.window_end, server_eligible = excluded.server_eligible, health_derived = excluded.health_derived
  where public.achievement_definitions.version <= excluded.version;
