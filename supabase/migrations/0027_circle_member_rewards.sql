-- 0027_circle_member_rewards.sql
-- Profile frames and banners other people can see must be backed by something the server verifies (ADR 0024). Additive; not
-- applied to any hosted database. (0026 belongs to another worker.)
--
-- Why: every frame and banner before this came from Milo's growth, which the server deliberately never accepts, so
-- `set_profile_cosmetics` refused them and nobody else saw one. This adds four that the server CAN check:
--   * Two from personal achievements the server verified itself (0019: at least two contributing members):
--       profilebanner:podpower  <- pod-power          profileframe:finisher <- challenge-finisher
--   * Two from CIRCLE achievements (0023), claimed by a member who took part in them:
--       profilebanner:steadyweek <- circle-steady-week    profileframe:steadymonth <- circle-steady-month
-- "First Pod" and "Day One Crew" are NOT used: 0019 grants both to anyone who owns a circle, so one person alone could earn
-- them in a minute. A reward other people see is not tied to something that cheap.
--
-- 1. `claim_reward` (0019) keeps every rule. It additionally refuses a frame or banner unless its achievement is
--    server-eligible AND the caller's unlock was verified by the server (a device-evaluated unlock never earns something
--    others see), and lets a frame/banner come from an achievement without being that achievement's one wardrobe `reward_id`.
-- 2. `claim_circle_member_reward(target_circle, circle_achievement)` grants a circle achievement's frame/banner to ONE
--    member, once per (person, reward). The caller must be a CURRENT member of the circle, the circle must hold the
--    achievement (`circle_achievements`, written only by the server's evaluator), and the caller must have really taken
--    part: at least THREE distinct kept days (the evaluator's `minimumKeptDaysPerMember`) in a commitment the 0023 rules
--    count (one at least TWO real members kept, a creation lead of 24 hours, a ceiling-pinned member ignored), on or before
--    the day of the unlock. The days come from 0023's `circle_member_days`, so blocked people are ignored relative to the
--    caller (someone who blocked the only other contributor, or was blocked by them, has no qualifying commitment) and a
--    person who left or was removed is no longer a member. Nothing the client sends is trusted beyond the two ids.
--    Answers 'granted', 'already' or 'rejected'. The grant key is the one `claim_reward` derives, so a second circle with
--    the same achievement, or a second call, is 'already'.
-- Residual risk (docs/SECURITY.md, as 0023): two accounts of one person who both keep real days in a circle can pass.

-- 1. New rewards ---------------------------------------------------------------------------------------------------------
insert into public.reward_definitions (id, kind, name, rarity, source_type, source_ref)
values
  ('profileframe:finisher', 'profileframe', 'Finisher frame', 'uncommon', 'achievement', 'challenge-finisher'),
  ('profilebanner:podpower', 'profilebanner', 'Pod Power banner', 'rare', 'achievement', 'pod-power'),
  ('profileframe:steadymonth', 'profileframe', 'Steady month frame', 'rare', 'achievement', 'circle-steady-month'),
  ('profilebanner:steadyweek', 'profilebanner', 'Steady week banner', 'uncommon', 'achievement', 'circle-steady-week')
on conflict (id) do update set kind = excluded.kind, name = excluded.name, rarity = excluded.rarity,
  source_type = excluded.source_type, source_ref = excluded.source_ref;

-- 2. claim_reward: same as 0019, plus the two frame/banner rules ---------------------------------------------------------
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
  is_profile boolean;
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
  -- Growth, consistency days, seasons and campaigns are computed on the device: never granted here.
  if def.source_type <> 'achievement' then
    return 'rejected';
  end if;
  if exists (select 1 from public.cosmetic_inventory i where i.user_id = me and i.cosmetic_ref = def.id) then
    return 'already';
  end if;
  is_profile := def.kind in ('profileframe', 'profilebanner');
  select * into achievement from public.achievement_definitions a where a.id = def.source_ref;
  -- A circle achievement is not in this table: it is claimed through claim_circle_member_reward.
  if not found or (achievement.reward_id is distinct from def.id and not is_profile) then
    return 'rejected';
  end if;
  -- What other people see must have been checked by the server, not reported.
  if is_profile and not achievement.server_eligible then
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
revoke execute on function public.claim_reward(text, text) from public, anon;
grant execute on function public.claim_reward(text, text) to authenticated;

-- 3. Circle member rewards -------------------------------------------------------------------------------------------------
create function public.claim_circle_member_reward(target_circle uuid, circle_achievement text)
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
