-- 0024_profile_cosmetics.sql
-- Profile frames and banners (ADR 0019). Additive; not applied to any hosted database.
--
-- * `profiles.equipped_frame_id` / `equipped_banner_id` hold what a person wears on their profile. They are written
--   only by `set_profile_cosmetics`, which refuses anything not in the caller's `cosmetic_inventory` (0018). API roles
--   have no INSERT/UPDATE privilege on those two columns (column-level grants below).
-- * `public_profiles` (and `list_friend_connections`) expose them only to a viewer who is already authorised to see
--   the owner's cosmetics: the owner, an accepted friend, or someone who shares a circle or a group challenge with
--   them, and never to either side of a block. An item that is no longer owned, or that comes from a health-derived
--   achievement the owner keeps private (or never sent), is not exposed.
-- * Losing ownership (a deleted inventory row) clears the stored id. Account deletion cascades through `profiles`.

alter table public.profiles
  add column equipped_frame_id text references public.reward_definitions (id) on delete set null,
  add column equipped_banner_id text references public.reward_definitions (id) on delete set null;

-- 1. No direct client write of the new columns --------------------------------------------------------------------------
-- 0001 granted table-level insert/update to authenticated. Replace it with column-level grants for every other column.
do $$
declare
  cols text;
begin
  select string_agg(format('%I', column_name), ', ' order by ordinal_position) into cols
  from information_schema.columns
  where table_schema = 'public' and table_name = 'profiles'
    and column_name not in ('equipped_frame_id', 'equipped_banner_id');
  revoke insert, update on table public.profiles from authenticated;
  execute format('grant insert (%s) on table public.profiles to authenticated', cols);
  execute format('grant update (%s) on table public.profiles to authenticated', cols);
end;
$$;

-- 2. Who may see a person's cosmetics ----------------------------------------------------------------------------------------
create function init_authorization.can_see_cosmetics(owner uuid)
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
          )
        )
      )
    );
$$;
revoke execute on function init_authorization.can_see_cosmetics(uuid) from public, anon, authenticated;
grant execute on function init_authorization.can_see_cosmetics(uuid) to authenticated;

-- The reward id another viewer may see on `owner`'s profile, or null. `reward` is the stored id.
create function init_authorization.visible_cosmetic(owner uuid, reward text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select r.id
  from public.reward_definitions r
  where r.id = reward
    and r.kind in ('profileframe', 'profilebanner')
    and init_authorization.can_see_cosmetics(owner)
    and exists (select 1 from public.cosmetic_inventory i where i.user_id = owner and i.cosmetic_ref = r.id)
    and (
      owner = (select auth.uid())
      or r.source_type <> 'achievement'
      or not coalesce((select d.health_derived from public.achievement_definitions d where d.id = r.source_ref), false)
      or exists (
        select 1 from public.user_achievements u
        where u.user_id = owner and u.achievement_id = r.source_ref and u.visibility <> 'private'
      )
    );
$$;
revoke execute on function init_authorization.visible_cosmetic(uuid, text) from public, anon, authenticated;
grant execute on function init_authorization.visible_cosmetic(uuid, text) to authenticated;

-- 3. The public projection ------------------------------------------------------------------------------------------------
-- Columns are only appended, so existing readers (friends, circles, challenges) are unaffected.
create or replace view public.public_profiles as
  select p.id, p.handle, p.display_name, p.bio, p.avatar_url, p.banner_url,
    init_authorization.visible_cosmetic(p.id, p.equipped_frame_id) as equipped_frame_id,
    init_authorization.visible_cosmetic(p.id, p.equipped_banner_id) as equipped_banner_id
  from public.profiles p
  where not init_authorization.is_blocked_with(p.id);

-- Friends carry their cosmetics only once the friendship is accepted (a pending request is not yet authorisation).
create or replace function public.list_friend_connections()
returns table (person jsonb, status text)
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('id', p.id, 'handle', p.handle, 'displayName', p.display_name, 'bio', p.bio, 'avatarURL', p.avatar_url,
      'equippedFrameID', case when f.accepted_at is not null then p.equipped_frame_id end,
      'equippedBannerID', case when f.accepted_at is not null then p.equipped_banner_id end),
    case when f.accepted_at is not null then 'friends'
         when f.requester_id = (select auth.uid()) then 'outgoing' else 'incoming' end
  from public.friendships f
  join public.public_profiles p on p.id = case when f.requester_id = (select auth.uid()) then f.recipient_id else f.requester_id end
  where (select auth.uid()) in (f.requester_id, f.recipient_id)
  order by lower(p.handle);
$$;

-- 4. Equipping ------------------------------------------------------------------------------------------------------------
-- Sets (or, with null, clears) what the caller wears. Refuses the whole call, changing nothing, when an id is not a
-- frame/banner the caller owns. Returns whether the request was stored.
create function public.set_profile_cosmetics(frame_id text, banner_id text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null then return false; end if;
  if frame_id is not null and not exists (
       select 1 from public.cosmetic_inventory i join public.reward_definitions r on r.id = i.cosmetic_ref
       where i.user_id = me and i.cosmetic_ref = frame_id and r.kind = 'profileframe') then
    return false;
  end if;
  if banner_id is not null and not exists (
       select 1 from public.cosmetic_inventory i join public.reward_definitions r on r.id = i.cosmetic_ref
       where i.user_id = me and i.cosmetic_ref = banner_id and r.kind = 'profilebanner') then
    return false;
  end if;
  update public.profiles set equipped_frame_id = frame_id, equipped_banner_id = banner_id where id = me;
  return found;
end;
$$;
revoke execute on function public.set_profile_cosmetics(text, text) from public, anon;
grant execute on function public.set_profile_cosmetics(text, text) to authenticated;

-- 5. Losing ownership clears what was worn ------------------------------------------------------------------------------
create function public.clear_unowned_cosmetics()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  update public.profiles set
    equipped_frame_id = case when equipped_frame_id = old.cosmetic_ref then null else equipped_frame_id end,
    equipped_banner_id = case when equipped_banner_id = old.cosmetic_ref then null else equipped_banner_id end
  where id = old.user_id and (equipped_frame_id = old.cosmetic_ref or equipped_banner_id = old.cosmetic_ref);
  return old;
end;
$$;
revoke execute on function public.clear_unowned_cosmetics() from public, anon, authenticated;
create trigger clear_unowned_cosmetics
  after delete on public.cosmetic_inventory
  for each row execute function public.clear_unowned_cosmetics();
