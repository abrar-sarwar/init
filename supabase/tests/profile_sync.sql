begin;

insert into auth.users (id) values
  ('a5000000-0000-4000-8000-000000000001'),
  ('b5000000-0000-4000-8000-000000000002');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'a5000000-0000-4000-8000-000000000001', true);

select public.save_own_profile('{
  "id": "a5000000-0000-4000-8000-000000000001",
  "handle": "profile.test",
  "displayName": "Profile test",
  "interests": ["reading"],
  "participation": "withFriends",
  "onboardingCompletedAt": "2026-11-30T00:00:00Z",
  "miloAppearance": {"accessoryID": "star"},
  "showsMiloToOthers": false
}'::jsonb);

do $$
begin
  if not exists (
    select from public.profiles where id = auth.uid()
      and handle = 'profile.test'
      and display_name = 'Profile test'
      and interests = array['reading']
      and participation = 'withFriends'
      and onboarding_completed_at = '2026-11-30T00:00:00Z'::timestamptz
      and milo_appearance ->> 'accessoryID' = 'star'
      and not shows_milo_to_others
  ) or not public.profile_handle_available('profile.test') then
    raise exception 'Profile preferences did not round-trip for their owner';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'b5000000-0000-4000-8000-000000000002', true);

select public.save_own_profile('{
  "id": "a5000000-0000-4000-8000-000000000001",
  "handle": "spoofed",
  "displayName": "Forged profile",
  "interests": []
}'::jsonb);

do $$
begin
  if exists (select from public.profiles where id <> auth.uid())
    or not exists (
      select from public.public_profiles
      where id = 'a5000000-0000-4000-8000-000000000001' and handle = 'profile.test'
    )
    or public.profile_handle_available('profile.test') then
    raise exception 'Peer visibility, write authorization, or handle uniqueness failed';
  end if;
end;
$$;

reset role;
set local role anon;
do $$
begin
  if has_function_privilege('public.save_own_profile(jsonb)', 'EXECUTE')
    or has_function_privilege('public.profile_handle_available(text)', 'EXECUTE') then
    raise exception 'Anonymous users can call profile RPCs';
  end if;
end;
$$;

rollback;
