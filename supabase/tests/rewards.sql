-- Rewards (migration 0018): the server grants only what its own records support, idempotently; the
-- inventory is own-rows read-only; nothing can be written by an API role; account deletion cascades.
-- Run on a disposable local database after applying every migration:
--   psql -X -v ON_ERROR_STOP=1 -f supabase/tests/rewards.sql
begin;

insert into auth.users (id) values
  ('a8000000-0000-4000-8000-00000000000a'), -- me
  ('b8000000-0000-4000-8000-00000000000b'), -- someone with nothing
  ('c8000000-0000-4000-8000-00000000000c'); -- owns a circle, so day-one-crew is checkable

insert into public.circles (id, owner_id, name, visibility) values
  ('f8000000-0000-4000-8000-000000000001', 'c8000000-0000-4000-8000-00000000000c', 'Founders', 'private');

set local role authenticated;

-- The catalog is readable by a signed-in user, is seeded, and is consistent with the achievements.
select set_config('request.jwt.claim.sub', 'a8000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if (select count(*) from public.reward_definitions) < 40 then
    raise exception 'the reward catalog is not seeded';
  end if;
  if exists (
    select 1 from public.achievement_definitions a
    where a.reward_id is not null and not exists (
      select 1 from public.reward_definitions r
      where r.id = a.reward_id and r.source_type = 'achievement' and r.source_ref = a.id)
  ) then
    raise exception 'an achievement points at a reward that does not come from it';
  end if;
  if exists (select 1 from public.achievement_definitions where rarity in ('rare', 'epic', 'legendary') and reward_id is null) then
    raise exception 'a rare or better achievement has no reward';
  end if;
end;
$$;

-- Nothing held yet: a claim is rejected, whatever the client says.
do $$
begin
  if public.claim_reward('hat:crown', 'grant:hat:crown:achievement:first-commitment') <> 'rejected' then
    raise exception 'a reward was granted for an achievement the server does not hold';
  end if;
  if exists (select 1 from public.cosmetic_inventory) then
    raise exception 'a rejected claim left a row behind';
  end if;
end;
$$;

-- Hold a device-evaluated unlock, then the claim is granted once and only once.
do $$
begin
  perform public.submit_achievement_unlock('first-commitment', 'unlock:first-commitment', now() - interval '1 hour', 'friends', 1);
  if public.claim_reward('hat:crown', 'grant:hat:crown:achievement:first-commitment') <> 'granted' then
    raise exception 'a held achievement did not grant its reward';
  end if;
  if public.claim_reward('hat:crown', 'grant:hat:crown:achievement:first-commitment') <> 'already' then
    raise exception 'claiming twice should be already';
  end if;
  if (select count(*) from public.cosmetic_inventory where cosmetic_ref = 'hat:crown') <> 1 then
    raise exception 'the same reward was stored twice';
  end if;
  if (select count(*) from public.reward_grants where cosmetic_ref = 'hat:crown') <> 1 then
    raise exception 'the audit has a duplicate';
  end if;
  if (select array_agg(r order by r) from public.list_my_rewards() as r) is distinct from array['hat:crown'] then
    raise exception 'list_my_rewards does not list the inventory';
  end if;
end;
$$;

-- The key must be exactly the one the server derives; unknown rewards and made-up keys are refused.
do $$
begin
  if public.claim_reward('hat:party', 'grant:hat:crown:achievement:first-commitment') <> 'rejected' then
    raise exception 'a key for a different reward was accepted';
  end if;
  if public.claim_reward('hat:party', 'grant:hat:party:achievement:first-focus-session') <> 'rejected' then
    raise exception 'a reward for an achievement I do not hold was accepted';
  end if;
  if public.claim_reward('hat:nonexistent', 'grant:hat:nonexistent:achievement:first-goal') <> 'rejected' then
    raise exception 'an unknown reward was accepted';
  end if;
  if public.claim_reward('hat:crown', 'grant:hat:crown:achievement:first-goal') <> 'rejected' then
    raise exception 'a key naming another source was accepted';
  end if;
end;
$$;

-- Consistency days and growth are never granted by the server: it has no way to be told they happened.
do $$
declare
  one record;
begin
  for one in select id, source_type, source_ref from public.reward_definitions where source_type <> 'achievement' loop
    if public.claim_reward(one.id, 'grant:' || one.id || ':' || one.source_type || ':' || one.source_ref) <> 'rejected' then
      raise exception 'the server granted % from a source it cannot check (%)', one.id, one.source_type;
    end if;
  end loop;
  if not exists (select 1 from public.reward_definitions where source_type = 'track')
     or not exists (select 1 from public.reward_definitions where source_type = 'growth') then
    raise exception 'fixture: expected track and growth rewards in the catalog';
  end if;
end;
$$;

-- A server-eligible achievement: a reported-but-unchecked unlock cannot be turned into a reward, and a
-- checked one can. Someone with no circle cannot claim it at all.
select set_config('request.jwt.claim.sub', 'b8000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if public.submit_achievement_unlock('day-one-crew', 'unlock:day-one-crew', now(), 'friends', 1) <> 'rejected' then
    raise exception 'fixture: someone with no circle should not hold day-one-crew';
  end if;
  if public.claim_reward('decoration:fireflies', 'grant:decoration:fireflies:achievement:day-one-crew') <> 'rejected' then
    raise exception 'a server-checkable reward was granted without a verified unlock';
  end if;
end;
$$;

-- An unverified row (as if written by something other than the checking function) is not enough either.
reset role;
insert into public.user_achievements (user_id, achievement_id, unlocked_at, definition_version, visibility, idempotency_key, verified)
  values ('b8000000-0000-4000-8000-00000000000b', 'day-one-crew', now(), 1, 'friends', 'unlock:day-one-crew', false)
  on conflict do nothing;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b8000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if public.claim_reward('decoration:fireflies', 'grant:decoration:fireflies:achievement:day-one-crew') <> 'rejected' then
    raise exception 'a server-eligible reward was granted from an unverified unlock';
  end if;
end;
$$;

-- The founder holds a verified unlock and gets the reward.
select set_config('request.jwt.claim.sub', 'c8000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if public.submit_achievement_unlock('day-one-crew', 'unlock:day-one-crew', now(), 'friends', 1) <> 'accepted' then
    raise exception 'fixture: the circle owner should hold day-one-crew';
  end if;
  if public.claim_reward('decoration:fireflies', 'grant:decoration:fireflies:achievement:day-one-crew') <> 'granted' then
    raise exception 'a verified server-eligible unlock did not grant its reward';
  end if;
end;
$$;

-- Own rows only: I cannot see another person's inventory or audit.
select set_config('request.jwt.claim.sub', 'a8000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if exists (select 1 from public.cosmetic_inventory where user_id <> 'a8000000-0000-4000-8000-00000000000a') then
    raise exception 'another person''s inventory is visible';
  end if;
  if exists (select 1 from public.reward_grants where user_id <> 'a8000000-0000-4000-8000-00000000000a') then
    raise exception 'another person''s audit is visible';
  end if;
end;
$$;

-- No API role can write the tables directly, and anonymous callers cannot claim.
do $$
begin
  begin
    insert into public.cosmetic_inventory (user_id, cosmetic_ref, source_type, source_ref, grant_key)
      values ('a8000000-0000-4000-8000-00000000000a', 'hat:party', 'achievement', 'first-focus-session',
              'grant:hat:party:achievement:first-focus-session');
    raise exception 'a client wrote the inventory directly';
  exception when insufficient_privilege then
    null;
  end;
  begin
    delete from public.cosmetic_inventory;
    raise exception 'a client deleted from the inventory';
  exception when insufficient_privilege then
    null;
  end;
  begin
    update public.reward_grants set cosmetic_ref = 'hat:party';
    raise exception 'a client edited the audit';
  exception when insufficient_privilege then
    null;
  end;
  begin
    insert into public.reward_definitions (id, kind, name, rarity, source_type, source_ref)
      values ('hat:free', 'hat', 'Free hat', 'common', 'achievement', 'first-goal');
    raise exception 'a client wrote the catalog';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;
set local role anon;
do $$
begin
  begin
    perform public.claim_reward('hat:crown', 'grant:hat:crown:achievement:first-commitment');
    raise exception 'the anonymous role can claim a reward';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;

-- Deleting the account removes everything it owns.
do $$
begin
  if not exists (select 1 from public.cosmetic_inventory where user_id = 'a8000000-0000-4000-8000-00000000000a') then
    raise exception 'fixture: expected inventory rows before deletion';
  end if;
  delete from auth.users where id = 'a8000000-0000-4000-8000-00000000000a';
  if exists (select 1 from public.cosmetic_inventory where user_id = 'a8000000-0000-4000-8000-00000000000a')
     or exists (select 1 from public.reward_grants where user_id = 'a8000000-0000-4000-8000-00000000000a') then
    raise exception 'account deletion left reward rows behind';
  end if;
end;
$$;

rollback;
\echo 'rewards: all checks passed'
