-- 0018_rewards.sql
-- Milo's rewards (ADR 0018, InItCore.RewardCatalog / RewardGrantService). Additive; not applied to any
-- hosted database. Migrations 0015 (circle identity) and 0016/0017 belong to other work and already exist.
--
-- * `reward_definitions` is the reward catalog, seeded here from the app's `RewardCatalog.standard`
--   (a contract test pins the two together) and readable by every signed-in user.
-- * `cosmetic_inventory` is what a person owns: one row per (user, reward), idempotent on the grant key
--   `grant:<reward id>:<source>`. Own rows are readable; nothing is writable by API roles.
-- * `reward_grants` is the append-only audit of grants the server made.
-- * The only write path is `claim_reward`, a SECURITY DEFINER function acting as auth.uid(). It grants a
--   reward only when the reward's source is an achievement and the caller holds that achievement in
--   `user_achievements` (0017) - and, for a server-eligible achievement, only when the server itself
--   verified it. It never reads a client-supplied claim of consistency days or growth: those come from
--   data that stays on the device, so the server has no function that accepts them.
-- * Which look a person wears is already synced by the profile (`profiles.milo_appearance`), so there is
--   no separate equipped-look table. Equipping an unowned item is stopped on the device and by the
--   catalog's sanitizer when another person's look is drawn.
-- * Everything cascades from profiles, so deleting an account deletes its inventory.
--
-- The achievement catalog is re-seeded below (same upsert as 0017, `where version <= excluded.version`)
-- because rewards were linked to achievements and "Milo's Best Friend" moved to growth (version 2).

insert into public.achievement_definitions
  (id, version, title, detail, artwork_id, category, rarity, target, default_sharing, reward_id, window_start, window_end, server_eligible, health_derived)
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
  ('locked-in', 1, 'Locked In', 'Keep one commitment on seven scheduled days in a row. Rest days don''t break it.', 'vine-ladder', 'consistency', 'uncommon', 7, 'friends', 'expression:proud', null, null, false, false),
  ('unstoppable', 1, 'Unstoppable', 'Keep one commitment on thirty scheduled days in a row.', 'vine-tower', 'consistency', 'rare', 30, 'friends', 'accessory:ember', null, null, false, false),
  ('century-club', 1, 'Century Club', 'Complete 100 commitments.', 'pod-hundred', 'consistency', 'rare', 100, 'friends', 'hat:laurel', null, null, false, false),
  ('still-growing', 1, 'Still Growing', 'Complete 365 commitments.', 'great-tree', 'consistency', 'legendary', 365, 'friends', 'hat:canopy', null, null, false, false),
  ('growing-together', 1, 'Growing Together', 'Complete a commitment you share with a circle.', 'twin-sprouts', 'circle', 'common', 1, 'friends', null, null, null, false, false),
  ('better-together', 1, 'Better Together', 'Complete seven commitments you share with a circle.', 'pod-row', 'circle', 'uncommon', 7, 'friends', null, null, null, false, false),
  ('pod-power', 1, 'Pod Power', 'Complete a collective challenge with your circle.', 'pod-burst', 'circle', 'rare', 1, 'friends', 'accessory:podpin', null, null, true, false),
  ('day-one-crew', 1, 'Day One Crew', 'Be in a circle from the day it begins.', 'first-seeds', 'circle', 'rare', 1, 'friends', 'decoration:fireflies', null, null, true, false),
  ('first-pod', 1, 'First Pod', 'Start your first circle.', 'pod-single', 'circle', 'common', 1, 'friends', null, null, null, true, false),
  ('the-encourager', 1, 'The Encourager', 'Cheer on friends. Up to five different people a day count.', 'heart-leaf', 'social', 'uncommon', 25, 'friends', null, null, null, false, false),
  ('road-runner', 1, 'Road Runner', 'Walk 100,000 steps in total.', 'boots', 'activity', 'uncommon', 100000, 'private', 'shoes:trailblazers', null, null, false, true),
  ('the-long-way', 1, 'The Long Way', 'Cover 100 km on foot.', 'winding-path', 'activity', 'rare', 100000, 'private', 'shoes:hikers', null, null, false, true),
  ('gym-regular', 1, 'Gym Regular', 'Work out on 50 days, confirmed by your phone or watch.', 'dumbbell-pod', 'activity', 'rare', 50, 'private', 'accessory:sweatband', null, null, false, true),
  ('above-and-beyond', 1, 'Above and Beyond', 'Climb 1,000 flights of stairs.', 'stair-vine', 'activity', 'rare', 1000, 'private', 'background:summit', null, null, false, true),
  ('at-peace', 1, 'At Peace', 'Spend 100 mindful minutes.', 'lotus', 'personal', 'common', 100, 'private', null, null, null, false, true),
  ('locked-zone', 1, 'Locked Zone', 'Focus for 10 hours in total.', 'hourglass-pod', 'productivity', 'uncommon', 600, 'friends', null, null, null, false, false),
  ('academic-weapon', 1, 'Academic Weapon', 'Focus for 100 hours in total.', 'owl-book', 'productivity', 'epic', 6000, 'friends', 'hat:gradcap', null, null, false, false),
  ('early-bird', 1, 'Early Bird', 'Complete a commitment before 9 am on 14 different days.', 'sunrise', 'personal', 'uncommon', 14, 'friends', null, null, null, false, false),
  ('comeback-season', 1, 'Comeback Season', 'Come back to a daily commitment after a week away. Restarting counts.', 'return-leaf', 'personal', 'uncommon', 1, 'friends', 'expression:waving', null, null, false, false),
  ('milos-best-friend', 2, 'Milo''s Best Friend', 'Help Milo grow to the Sapling stage.', 'milo-badge', 'personal', 'rare', 4, 'friends', 'accessory:charm', null, null, false, false),
  ('day-one', 1, 'Day One', 'Be here in the first weeks.', 'first-light', 'special', 'epic', 1, 'friends', 'background:firstlight', timestamptz '2026-12-01T00:00:00Z', timestamptz '2027-01-15T00:00:00Z', false, false),
  ('season-winter-2026', 1, 'Winter Sprout', 'Complete 20 commitments this winter (Dec 2026 to Feb 2027).', 'frost-sprout', 'seasonal', 'rare', 20, 'friends', 'hat:frostcap', timestamptz '2026-12-01T00:00:00Z', timestamptz '2027-03-01T00:00:00Z', false, false),
  ('season-spring-2027', 1, 'Spring Bloom', 'Complete 20 commitments this spring (Mar to May 2027).', 'blossom', 'seasonal', 'rare', 20, 'friends', 'hat:tulip', timestamptz '2027-03-01T00:00:00Z', timestamptz '2027-06-01T00:00:00Z', false, false),
  ('season-summer-2027', 1, 'Summer Sprint', 'Complete 20 commitments this summer (Jun to Aug 2027).', 'sun-pod', 'seasonal', 'rare', 20, 'friends', 'accessory:lei', timestamptz '2027-06-01T00:00:00Z', timestamptz '2027-09-01T00:00:00Z', false, false),
  ('season-autumn-2027', 1, 'Autumn Harvest', 'Complete 20 commitments this autumn (Sep to Nov 2027).', 'harvest-leaf', 'seasonal', 'rare', 20, 'friends', 'hat:acorn', timestamptz '2027-09-01T00:00:00Z', timestamptz '2027-12-01T00:00:00Z', false, false),
  ('year-2027', 1, 'Year of the Garden', 'Complete 200 commitments during 2027.', 'garden-year', 'seasonal', 'epic', 200, 'friends', 'background:garden', timestamptz '2027-01-01T00:00:00Z', timestamptz '2028-01-01T00:00:00Z', false, false)
on conflict (id) do update set version = excluded.version, title = excluded.title, detail = excluded.detail,
  artwork_id = excluded.artwork_id, category = excluded.category, rarity = excluded.rarity, target = excluded.target,
  default_sharing = excluded.default_sharing, reward_id = excluded.reward_id, window_start = excluded.window_start,
  window_end = excluded.window_end, server_eligible = excluded.server_eligible, health_derived = excluded.health_derived
  where public.achievement_definitions.version <= excluded.version;

create table public.reward_definitions (
  id text primary key check (id ~ '^[a-z]+:[a-z0-9-]+$'),
  kind text not null check (kind in
    ('outfit', 'hat', 'accessory', 'expression', 'shoes', 'background', 'decoration', 'profileframe', 'profilebanner')),
  name text not null check (char_length(btrim(name)) between 1 and 60),
  rarity text not null check (rarity in ('common', 'uncommon', 'rare', 'epic', 'legendary')),
  source_type text not null check (source_type in ('achievement', 'track', 'growth', 'season', 'campaign')),
  -- An achievement id, a costume track id, a growth stage number, a season or a campaign slug.
  source_ref text not null check (char_length(source_ref) between 1 and 64),
  created_at timestamptz not null default now()
);

create table public.cosmetic_inventory (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  cosmetic_ref text not null references public.reward_definitions (id),
  source_type text not null check (source_type in ('achievement', 'track', 'growth', 'season', 'campaign')),
  source_ref text not null,
  -- `grant:<cosmetic ref>:<source type>:<source ref>`: claiming the same grant twice is one grant.
  grant_key text not null check (grant_key = 'grant:' || cosmetic_ref || ':' || source_type || ':' || source_ref),
  -- True when the server checked the source against its own records (always, for what it grants itself).
  verified boolean not null default true,
  granted_at timestamptz not null default now(),
  constraint cosmetic_inventory_unique_item unique (user_id, cosmetic_ref),
  constraint cosmetic_inventory_unique_key unique (user_id, grant_key)
);

create table public.reward_grants (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  grant_key text not null,
  cosmetic_ref text not null references public.reward_definitions (id),
  source_type text not null,
  source_ref text not null,
  -- The achievement unlock the server saw when it granted (null for non-achievement sources).
  basis_achievement text references public.achievement_definitions (id),
  created_at timestamptz not null default now(),
  constraint reward_grants_unique_key unique (user_id, grant_key)
);

create index cosmetic_inventory_user_idx on public.cosmetic_inventory (user_id, granted_at desc);
create index reward_grants_user_idx on public.reward_grants (user_id, created_at desc);

alter table public.reward_definitions enable row level security;
alter table public.cosmetic_inventory enable row level security;
alter table public.reward_grants enable row level security;

revoke all on table public.reward_definitions from public, anon, authenticated;
revoke all on table public.cosmetic_inventory from public, anon, authenticated;
revoke all on table public.reward_grants from public, anon, authenticated;
grant select on table public.reward_definitions to authenticated;
grant select on table public.cosmetic_inventory to authenticated;
grant select on table public.reward_grants to authenticated;

create policy "reward definitions: catalog is public to members"
  on public.reward_definitions for select to authenticated using (true);
create policy "cosmetic inventory: own rows"
  on public.cosmetic_inventory for select to authenticated using (user_id = (select auth.uid()));
create policy "reward grants: own rows"
  on public.reward_grants for select to authenticated using (user_id = (select auth.uid()));

-- Confirms a reward against the server's own records and records it. Returns 'granted' (new), 'already'
-- (known; nothing changes) or 'rejected' (unknown reward, wrong key, a source the server cannot check,
-- or the caller does not hold the achievement it comes from). The client's claim alone is never enough.
create function public.claim_reward(reward text, grant_key text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  def public.reward_definitions;
  held public.user_achievements;
  achievement public.achievement_definitions;
  expected_key text;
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
  -- Consistency days and growth are computed on the device from data the server never receives, so the
  -- server does not grant them and has no way to be told they happened.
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
  -- A server-eligible unlock must have been checked by the server itself, not just reported.
  if achievement.server_eligible and not held.verified then
    return 'rejected';
  end if;
  insert into public.cosmetic_inventory (user_id, cosmetic_ref, source_type, source_ref, grant_key, verified)
  values (me, def.id, def.source_type, def.source_ref, grant_key, true)
  on conflict do nothing;
  insert into public.reward_grants (user_id, grant_key, cosmetic_ref, source_type, source_ref, basis_achievement)
  values (me, grant_key, def.id, def.source_type, def.source_ref, def.source_ref)
  on conflict do nothing;
  return 'granted';
end;
$$;

-- The reward ids the caller owns.
create function public.list_my_rewards()
returns setof text
language sql stable security definer set search_path = ''
as $$
  select i.cosmetic_ref from public.cosmetic_inventory i
  where i.user_id = (select auth.uid()) order by i.granted_at, i.cosmetic_ref;
$$;

revoke execute on function public.claim_reward(text, text) from public, anon;
revoke execute on function public.list_my_rewards() from public, anon;
grant execute on function public.claim_reward(text, text) to authenticated;
grant execute on function public.list_my_rewards() to authenticated;

insert into public.reward_definitions (id, kind, name, rarity, source_type, source_ref)
values
  ('outfit:gym', 'outfit', 'Gym Milo', 'uncommon', 'track', 'gym'),
  ('outfit:scholar', 'outfit', 'Scholar Milo', 'uncommon', 'track', 'scholar'),
  ('outfit:programmer', 'outfit', 'Developer Milo', 'uncommon', 'track', 'developer'),
  ('outfit:sleepy', 'outfit', 'Sleepy Milo', 'uncommon', 'track', 'rested'),
  ('outfit:explorer', 'outfit', 'Explorer Milo', 'uncommon', 'track', 'explorer'),
  ('outfit:chef', 'outfit', 'Chef Milo', 'uncommon', 'track', 'chef'),
  ('outfit:cowboy', 'outfit', 'Cowboy Milo', 'common', 'achievement', 'first-challenge'),
  ('outfit:winter', 'outfit', 'Winter Milo', 'uncommon', 'season', 'winter'),
  ('outfit:astronaut', 'outfit', 'Astronaut Milo', 'common', 'achievement', 'seven-days'),
  ('outfit:musician', 'outfit', 'Musician Milo', 'uncommon', 'track', 'musician'),
  ('outfit:runner', 'outfit', 'Runner Milo', 'uncommon', 'track', 'runner'),
  ('outfit:bookworm', 'outfit', 'Bookworm Milo', 'uncommon', 'track', 'bookworm'),
  ('outfit:photographer', 'outfit', 'Photographer Milo', 'uncommon', 'track', 'photographer'),
  ('outfit:artist', 'outfit', 'Artist Milo', 'uncommon', 'track', 'artist'),
  ('outfit:linguist', 'outfit', 'Language Explorer Milo', 'uncommon', 'track', 'linguist'),
  ('outfit:founder', 'outfit', 'Founder Milo', 'uncommon', 'track', 'founder'),
  ('hat:party', 'hat', 'Party hat', 'common', 'achievement', 'first-focus-session'),
  ('hat:crown', 'hat', 'Crown', 'common', 'achievement', 'first-commitment'),
  ('hat:laurel', 'hat', 'Laurel wreath', 'rare', 'achievement', 'century-club'),
  ('hat:canopy', 'hat', 'Canopy crown', 'legendary', 'achievement', 'still-growing'),
  ('hat:gradcap', 'hat', 'Graduation cap', 'epic', 'achievement', 'academic-weapon'),
  ('hat:frostcap', 'hat', 'Frost cap', 'rare', 'achievement', 'season-winter-2026'),
  ('hat:tulip', 'hat', 'Tulip sprout', 'rare', 'achievement', 'season-spring-2027'),
  ('hat:acorn', 'hat', 'Acorn cap', 'rare', 'achievement', 'season-autumn-2027'),
  ('accessory:sunglasses', 'accessory', 'Sunglasses', 'common', 'achievement', 'first-circle'),
  ('accessory:medal', 'accessory', 'Medal', 'common', 'achievement', 'first-contribution'),
  ('accessory:ember', 'accessory', 'Ember pin', 'rare', 'achievement', 'unstoppable'),
  ('accessory:podpin', 'accessory', 'Pod pin', 'rare', 'achievement', 'pod-power'),
  ('accessory:sweatband', 'accessory', 'Sweatband', 'rare', 'achievement', 'gym-regular'),
  ('accessory:charm', 'accessory', 'Friendship charm', 'rare', 'achievement', 'milos-best-friend'),
  ('accessory:lei', 'accessory', 'Flower lei', 'rare', 'achievement', 'season-summer-2027'),
  ('expression:proud', 'expression', 'Proud', 'uncommon', 'achievement', 'locked-in'),
  ('expression:waving', 'expression', 'Waving hello', 'uncommon', 'achievement', 'comeback-season'),
  ('expression:relaxed', 'expression', 'Relaxed', 'uncommon', 'growth', '2'),
  ('shoes:hikers', 'shoes', 'Trail hikers', 'rare', 'achievement', 'the-long-way'),
  ('shoes:trailblazers', 'shoes', 'Trailblazers', 'uncommon', 'achievement', 'road-runner'),
  ('background:night', 'background', 'Starry night', 'uncommon', 'achievement', 'challenge-finisher'),
  ('background:stage', 'background', 'Spotlight', 'rare', 'campaign', 'a-reward-from-a-featured'),
  ('background:summit', 'background', 'Summit', 'rare', 'achievement', 'above-and-beyond'),
  ('background:firstlight', 'background', 'First light', 'epic', 'achievement', 'day-one'),
  ('background:garden', 'background', 'Garden year', 'epic', 'achievement', 'year-2027'),
  ('decoration:blossoms', 'decoration', 'Blossoms', 'uncommon', 'season', 'spring'),
  ('decoration:sunshine', 'decoration', 'Sunshine', 'uncommon', 'season', 'summer'),
  ('decoration:leaves', 'decoration', 'Falling leaves', 'uncommon', 'season', 'autumn'),
  ('decoration:snow', 'decoration', 'Snowfall', 'uncommon', 'season', 'winter'),
  ('decoration:fireflies', 'decoration', 'Fireflies', 'rare', 'achievement', 'day-one-crew'),
  ('decoration:lanterns', 'decoration', 'Lanterns', 'rare', 'growth', '4'),
  ('profileframe:leaf', 'profileframe', 'Leaf frame', 'uncommon', 'growth', '3'),
  ('profileframe:bloom', 'profileframe', 'Bloom frame', 'epic', 'growth', '5'),
  ('profilebanner:meadow', 'profilebanner', 'Meadow banner', 'rare', 'growth', '4'),
  ('profilebanner:grove', 'profilebanner', 'Grove banner', 'legendary', 'growth', '6')
on conflict (id) do update set kind = excluded.kind, name = excluded.name, rarity = excluded.rarity,
  source_type = excluded.source_type, source_ref = excluded.source_ref;
