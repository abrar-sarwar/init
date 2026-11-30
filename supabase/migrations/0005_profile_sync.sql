alter table public.profiles
  add column interests text[] not null default '{}',
  add column participation text check (participation in ('independently', 'withFriends', 'findCommunity')),
  add column onboarding_completed_at timestamptz;

-- Availability uses the same case-insensitive namespace as the unique index, even when a
-- profile is hidden. It exposes only whether the caller can claim the supplied handle.
create function public.profile_handle_available(candidate text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null
    and candidate ~ '^[a-z0-9_][a-z0-9_.]{1,18}[a-z0-9_]$'
    and not exists (
      select 1 from public.profiles p
      where lower(p.handle) = candidate and p.id <> (select auth.uid())
    );
$$;

revoke execute on function public.profile_handle_available(text) from public, anon;
grant execute on function public.profile_handle_available(text) to authenticated;

-- Ignore immutable profile fields from the client and let the table apply its owner RLS.
-- Reading nullable fields from the descriptor also lets the owner explicitly clear them.
create function public.save_own_profile(descriptor jsonb)
returns boolean
language sql
security invoker
set search_path = ''
as $$
  with saved as (
    update public.profiles set
      handle = descriptor ->> 'handle',
      display_name = descriptor ->> 'displayName',
      bio = descriptor ->> 'bio',
      avatar_url = descriptor ->> 'avatarURL',
      banner_url = descriptor ->> 'bannerURL',
      theme_id = descriptor ->> 'themeID',
      interests = array(select jsonb_array_elements_text(descriptor -> 'interests')),
      participation = descriptor ->> 'participation',
      onboarding_completed_at = (descriptor ->> 'onboardingCompletedAt')::timestamptz,
      milo_appearance = descriptor -> 'miloAppearance',
      shows_milo_to_others = coalesce((descriptor ->> 'showsMiloToOthers')::boolean, true)
    where id = (select auth.uid()) and id = (descriptor ->> 'id')::uuid
    returning id
  )
  select exists (select 1 from saved);
$$;

revoke execute on function public.save_own_profile(jsonb) from public, anon;
grant execute on function public.save_own_profile(jsonb) to authenticated;
