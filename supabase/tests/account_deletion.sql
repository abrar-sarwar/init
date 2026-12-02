-- Account deletion (migration 0025): a rich user deletes their account and nothing anywhere still refers to them,
-- other people's data stays whole, ownership and shared commitments are handed over, sessions end, and nobody can
-- delete anyone else. Run on a disposable local database only.
begin;

-- R = rich user who deletes. A = friend and circle admin. B = longest-standing plain member. C = other commitment
-- member. X = stranger who is blocked both ways. Y = bystander with nothing, who deletes themselves first.
insert into auth.users (id) values
  ('aa900000-0000-4000-8000-00000000000a'),
  ('ba900000-0000-4000-8000-00000000000b'),
  ('ca900000-0000-4000-8000-00000000000c'),
  ('da900000-0000-4000-8000-00000000000d'),
  ('ea900000-0000-4000-8000-00000000000e'),
  ('fa900000-0000-4000-8000-00000000000f');

-- Circles. O1: R owns, A admin, B member. O2: R alone. O3: R owns, only B (no admin). K: A owns, R and B belong.
insert into public.circles (id, owner_id, name, visibility, avatar_path, identity_kind) values
  ('c9000000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a', 'O1 owned by R', 'private', null, 'default'),
  ('c9000000-0000-4000-8000-000000000002', 'aa900000-0000-4000-8000-00000000000a', 'O2 only R', 'private',
     'c9000000-0000-4000-8000-000000000002/d9000000-0000-4000-8000-000000000002.png', 'image'),
  ('c9000000-0000-4000-8000-000000000003', 'aa900000-0000-4000-8000-00000000000a', 'O3 R and B', 'private', null, 'default'),
  ('c9000000-0000-4000-8000-000000000004', 'ba900000-0000-4000-8000-00000000000b', 'K owned by A', 'private', null, 'default');
select set_config('request.jwt.claim.sub', 'aa900000-0000-4000-8000-00000000000a', true);
insert into public.circle_members (circle_id, user_id, role, created_at) values
  ('c9000000-0000-4000-8000-000000000001', 'ca900000-0000-4000-8000-00000000000c', 'member', now() - interval '3 days'),
  ('c9000000-0000-4000-8000-000000000001', 'ba900000-0000-4000-8000-00000000000b', 'admin', now() - interval '1 day'),
  ('c9000000-0000-4000-8000-000000000003', 'ca900000-0000-4000-8000-00000000000c', 'member', now() - interval '2 days');
select set_config('request.jwt.claim.sub', 'ba900000-0000-4000-8000-00000000000b', true);
insert into public.circle_members (circle_id, user_id, role, created_at) values
  ('c9000000-0000-4000-8000-000000000004', 'aa900000-0000-4000-8000-00000000000a', 'member', now()),
  ('c9000000-0000-4000-8000-000000000004', 'ca900000-0000-4000-8000-00000000000c', 'member', now());
select set_config('request.jwt.claim.sub', '', true);
insert into storage.buckets (id, name) values ('circle-avatars', 'circle-avatars') on conflict do nothing;
insert into storage.objects (bucket_id, name, owner) values
  ('circle-avatars', 'c9000000-0000-4000-8000-000000000002/d9000000-0000-4000-8000-000000000002.png', 'aa900000-0000-4000-8000-00000000000a');

-- Join requests R made and decided.
insert into public.circle_join_requests (circle_id, user_id, status, decided_by, decided_at) values
  ('c9000000-0000-4000-8000-000000000004', 'da900000-0000-4000-8000-00000000000d', 'approved', 'aa900000-0000-4000-8000-00000000000a', now()),
  ('c9000000-0000-4000-8000-000000000001', 'ea900000-0000-4000-8000-00000000000e', 'pending', null, null);

-- Friends: R-A, R-B accepted; R requested X (pending); A-B accepted (must survive).
insert into public.friendships (requester_id, recipient_id, accepted_at) values
  ('aa900000-0000-4000-8000-00000000000a', 'ba900000-0000-4000-8000-00000000000b', now()),
  ('ca900000-0000-4000-8000-00000000000c', 'aa900000-0000-4000-8000-00000000000a', now()),
  ('aa900000-0000-4000-8000-00000000000a', 'ea900000-0000-4000-8000-00000000000e', null),
  ('ba900000-0000-4000-8000-00000000000b', 'ca900000-0000-4000-8000-00000000000c', now());
-- Blocks both ways.
insert into public.user_blocks (blocker_id, blocked_id) values
  ('aa900000-0000-4000-8000-00000000000a', 'ea900000-0000-4000-8000-00000000000e'),
  ('ea900000-0000-4000-8000-00000000000e', 'aa900000-0000-4000-8000-00000000000a');
-- Presence.
insert into public.friend_presence (user_id, shares, status) values
  ('aa900000-0000-4000-8000-00000000000a', true, 'online'), ('ba900000-0000-4000-8000-00000000000b', true, 'online');
insert into public.friend_presence_devices (user_id, device_id, status) values
  ('aa900000-0000-4000-8000-00000000000a', 'device-aaaaaaaa', 'online'), ('ba900000-0000-4000-8000-00000000000b', 'device-bbbbbbbb', 'online');
-- Discovery.
insert into public.discovery_settings (user_id, by_email, by_phone) values ('aa900000-0000-4000-8000-00000000000a', true, true);
insert into public.contact_match_usage (user_id, day, requests) values ('aa900000-0000-4000-8000-00000000000a', current_date, 3);

-- Direct messages both ways, and an unrelated conversation that must survive.
insert into public.direct_conversations (id, user_low, user_high) values
  ('d9100000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a', 'ba900000-0000-4000-8000-00000000000b'),
  ('d9100000-0000-4000-8000-000000000002', 'ba900000-0000-4000-8000-00000000000b', 'ca900000-0000-4000-8000-00000000000c');
insert into public.direct_messages (id, conversation_id, sender_id, body) values
  ('d9200000-0000-4000-8000-000000000001', 'd9100000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a', 'from R'),
  ('d9200000-0000-4000-8000-000000000002', 'd9100000-0000-4000-8000-000000000001', 'ba900000-0000-4000-8000-00000000000b', 'from A'),
  ('d9200000-0000-4000-8000-000000000003', 'd9100000-0000-4000-8000-000000000002', 'ba900000-0000-4000-8000-00000000000b', 'A to B');

-- Focus rooms: R hosts one A is invited to; A hosts one R joined.
insert into public.focus_rooms (id, host_id, title, access, starts_at) values
  ('f9000000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a', 'R room', 'invited', now()),
  ('f9000000-0000-4000-8000-000000000002', 'ba900000-0000-4000-8000-00000000000b', 'A room', 'friends', now());
insert into public.focus_room_invites (room_id, user_id) values
  ('f9000000-0000-4000-8000-000000000001', 'ba900000-0000-4000-8000-00000000000b'),
  ('f9000000-0000-4000-8000-000000000002', 'aa900000-0000-4000-8000-00000000000a');
insert into public.focus_room_events (id, room_id, user_id, kind) values
  (gen_random_uuid(), 'f9000000-0000-4000-8000-000000000002', 'aa900000-0000-4000-8000-00000000000a', 'join'),
  (gen_random_uuid(), 'f9000000-0000-4000-8000-000000000002', 'ba900000-0000-4000-8000-00000000000b', 'join');
insert into public.focus_room_notes (room_id, user_id, shared_note) values
  ('f9000000-0000-4000-8000-000000000002', 'aa900000-0000-4000-8000-00000000000a', 'note');

-- Commitments.
--   G1 in O1 by R, joined R, A, B (survives; new creator is the new circle owner A)
--   G2 no circle by R, joined R and C, X pending invite from R (survives; creator C; invite re-attributed to C)
--   G3 by R alone with a pending invite to X (deleted)
--   G4 in K by A, R joined with contributions (survives; R's rows go)
insert into public.group_challenges (id, creator_id, circle_id, title, kind, measure, target, metric_source, starts_at, ends_at, start_day, end_day) values
  ('91000000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000001', 'G1', 'collective', '{"unit":"steps"}', 100000, 'healthkit.steps', now() - interval '2 days', now() + interval '20 days', current_date - 2, current_date + 20),
  ('91000000-0000-4000-8000-000000000002', 'aa900000-0000-4000-8000-00000000000a', null, 'G2', 'collective', '{"unit":"steps"}', 100000, 'healthkit.steps', now() - interval '2 days', now() + interval '20 days', current_date - 2, current_date + 20),
  ('91000000-0000-4000-8000-000000000003', 'aa900000-0000-4000-8000-00000000000a', null, 'G3', 'collective', '{"unit":"steps"}', 100000, 'healthkit.steps', now() - interval '2 days', now() + interval '20 days', current_date - 2, current_date + 20),
  ('91000000-0000-4000-8000-000000000004', 'ba900000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000004', 'G4', 'collective', '{"unit":"steps"}', 100000, 'healthkit.steps', now() - interval '2 days', now() + interval '20 days', current_date - 2, current_date + 20);
insert into public.challenge_members (challenge_id, user_id, joined_at) values
  ('91000000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a', now() - interval '2 days'),
  ('91000000-0000-4000-8000-000000000001', 'ba900000-0000-4000-8000-00000000000b', now() - interval '1 day'),
  ('91000000-0000-4000-8000-000000000001', 'ca900000-0000-4000-8000-00000000000c', now() - interval '1 day'),
  ('91000000-0000-4000-8000-000000000002', 'aa900000-0000-4000-8000-00000000000a', now() - interval '2 days'),
  ('91000000-0000-4000-8000-000000000002', 'da900000-0000-4000-8000-00000000000d', now() - interval '1 day'),
  ('91000000-0000-4000-8000-000000000003', 'aa900000-0000-4000-8000-00000000000a', now() - interval '2 days'),
  ('91000000-0000-4000-8000-000000000004', 'aa900000-0000-4000-8000-00000000000a', now() - interval '1 day'),
  ('91000000-0000-4000-8000-000000000004', 'ba900000-0000-4000-8000-00000000000b', now() - interval '1 day'),
  ('91000000-0000-4000-8000-000000000004', 'ca900000-0000-4000-8000-00000000000c', now() - interval '1 day');
insert into public.challenge_invitations (challenge_id, invitee_id, invited_by) values
  ('91000000-0000-4000-8000-000000000002', 'ea900000-0000-4000-8000-00000000000e', 'aa900000-0000-4000-8000-00000000000a'),
  ('91000000-0000-4000-8000-000000000003', 'ea900000-0000-4000-8000-00000000000e', 'aa900000-0000-4000-8000-00000000000a');
insert into public.commitment_contributions (challenge_id, user_id, day, idempotency_key, value, completed) values
  ('91000000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a', current_date - 1, 'k1', 500, true),
  ('91000000-0000-4000-8000-000000000001', 'ba900000-0000-4000-8000-00000000000b', current_date - 1, 'k2', 700, true),
  ('91000000-0000-4000-8000-000000000001', 'ca900000-0000-4000-8000-00000000000c', current_date - 1, 'k3', 900, true),
  ('91000000-0000-4000-8000-000000000004', 'aa900000-0000-4000-8000-00000000000a', current_date - 1, 'k4', 400, true),
  ('91000000-0000-4000-8000-000000000004', 'ba900000-0000-4000-8000-00000000000b', current_date - 1, 'k5', 600, true);
insert into public.commitment_rest_days (challenge_id, user_id, day) values
  ('91000000-0000-4000-8000-000000000004', 'aa900000-0000-4000-8000-00000000000a', current_date - 1);

-- Activity, reactions, encouragements, preferences.
insert into public.circle_activity_events (id, circle_id, kind, actor_id, publisher_id, idempotency_key, occurred_at, commitment_id) values
  ('e9000000-0000-4000-8000-000000000001', 'c9000000-0000-4000-8000-000000000001', 'challenge_started', null, 'aa900000-0000-4000-8000-00000000000a', 'wide-1', now() - interval '1 day', '91000000-0000-4000-8000-000000000001'),
  ('e9000000-0000-4000-8000-000000000002', 'c9000000-0000-4000-8000-000000000004', 'member_joined', 'aa900000-0000-4000-8000-00000000000a', 'aa900000-0000-4000-8000-00000000000a', 'personal-1', now(), null),
  ('e9000000-0000-4000-8000-000000000003', 'c9000000-0000-4000-8000-000000000004', 'member_joined', 'ca900000-0000-4000-8000-00000000000c', 'ca900000-0000-4000-8000-00000000000c', 'personal-2', now(), null);
insert into public.circle_event_reactions (event_id, user_id, kind) values
  ('e9000000-0000-4000-8000-000000000003', 'aa900000-0000-4000-8000-00000000000a', 'cheer'),
  ('e9000000-0000-4000-8000-000000000001', 'ba900000-0000-4000-8000-00000000000b', 'cheer'),
  ('e9000000-0000-4000-8000-000000000003', 'ba900000-0000-4000-8000-00000000000b', 'cheer');
insert into public.circle_encouragements (circle_id, sender_id, recipient_id, preset) values
  ('c9000000-0000-4000-8000-000000000004', 'aa900000-0000-4000-8000-00000000000a', 'ca900000-0000-4000-8000-00000000000c', 'here'),
  ('c9000000-0000-4000-8000-000000000004', 'ca900000-0000-4000-8000-00000000000c', 'aa900000-0000-4000-8000-00000000000a', 'here'),
  ('c9000000-0000-4000-8000-000000000004', 'ca900000-0000-4000-8000-00000000000c', 'ba900000-0000-4000-8000-00000000000b', 'here');
insert into public.circle_notification_preferences (user_id, circle_id) values
  ('aa900000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000004'),
  ('ba900000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000004');
insert into public.circle_read_state (user_id, circle_id) values
  ('aa900000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000004'),
  ('ba900000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000004');

-- Goals, progress, shares.
insert into public.goals (id, owner_id, title, category, metric_kind, target_value, cadence) values
  ('b9000000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a', 'R goal', 'fitness', 'completion', 1, 'daily'),
  ('b9000000-0000-4000-8000-000000000002', 'ba900000-0000-4000-8000-00000000000b', 'A goal', 'fitness', 'completion', 1, 'daily');
insert into public.progress_entries (goal_id, owner_id, value) values
  ('b9000000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a', 1),
  ('b9000000-0000-4000-8000-000000000002', 'ba900000-0000-4000-8000-00000000000b', 1);
insert into public.goal_circle_shares (goal_id, circle_id) values
  ('b9000000-0000-4000-8000-000000000001', 'c9000000-0000-4000-8000-000000000004'),
  ('b9000000-0000-4000-8000-000000000002', 'c9000000-0000-4000-8000-000000000004');
insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at) values
  ('b9000000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a', 'whole', now()),
  ('b9000000-0000-4000-8000-000000000002', 'ba900000-0000-4000-8000-00000000000b', 'whole', now());

-- Achievements, rewards, inventory, cosmetics on the profile.
insert into public.user_achievements (user_id, achievement_id, unlocked_at, definition_version, visibility, idempotency_key, verified) values
  ('aa900000-0000-4000-8000-00000000000a', 'day-one-crew', now(), 1, 'friends', 'unlock:day-one-crew', true),
  ('ba900000-0000-4000-8000-00000000000b', 'day-one-crew', now(), 1, 'friends', 'unlock:day-one-crew', true);
insert into public.achievement_progress (user_id, achievement_id, progress) values
  ('aa900000-0000-4000-8000-00000000000a', 'day-one-crew', 1), ('ba900000-0000-4000-8000-00000000000b', 'day-one-crew', 1);
insert into public.achievement_events (user_id, idempotency_key, kind, subject_id, occurred_at)
  select u, 'event-1', 'circle_joined', gen_random_uuid(), now() from unnest(array['aa900000-0000-4000-8000-00000000000a'::uuid, 'ba900000-0000-4000-8000-00000000000b']) u;
insert into public.cosmetic_inventory (user_id, cosmetic_ref, source_type, source_ref, grant_key)
  select u, 'hat:party', 'achievement', 'first-focus-session', 'grant:hat:party:achievement:first-focus-session'
  from unnest(array['aa900000-0000-4000-8000-00000000000a'::uuid, 'ba900000-0000-4000-8000-00000000000b']) u;
insert into public.reward_grants (user_id, grant_key, cosmetic_ref, source_type, source_ref)
  select u, 'grant:hat:party:achievement:first-focus-session', 'hat:party', 'achievement', 'first-focus-session'
  from unnest(array['aa900000-0000-4000-8000-00000000000a'::uuid, 'ba900000-0000-4000-8000-00000000000b']) u;
update public.profiles set bio = 'R bio', milo_appearance = '{"hat":"party"}'::jsonb where id = 'aa900000-0000-4000-8000-00000000000a';

-- Sign-in state for R and for A (A's must survive). auth.sessions may be absent from a bare image.
do $$
declare
  have_sessions boolean := to_regclass('auth.sessions') is not null;
begin
  if have_sessions then
    execute $q$insert into auth.sessions (id, user_id) values
      ('55000000-0000-4000-8000-000000000001', 'aa900000-0000-4000-8000-00000000000a'),
      ('55000000-0000-4000-8000-000000000002', 'aa900000-0000-4000-8000-00000000000a'),
      ('55000000-0000-4000-8000-000000000003', 'ba900000-0000-4000-8000-00000000000b')$q$;
  end if;
  insert into auth.refresh_tokens (token, user_id, revoked) values
    ('r-token-1', 'aa900000-0000-4000-8000-00000000000a', false),
    ('r-token-2', 'aa900000-0000-4000-8000-00000000000a', false),
    ('a-token-1', 'ba900000-0000-4000-8000-00000000000b', false);
end;
$$;

create function pg_temp.cm_count(c uuid) returns integer language sql security definer as
  $f$ select count(*)::integer from public.challenge_members where challenge_id = c $f$;

-- Function surface -----------------------------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from information_schema.routine_privileges
             where specific_schema = 'public' and routine_name = 'delete_my_account' and grantee in ('PUBLIC', 'anon')) then
    raise exception 'delete_my_account must not be executable by PUBLIC or anon';
  end if;
  if not exists (select 1 from information_schema.routine_privileges
                 where specific_schema = 'public' and routine_name = 'delete_my_account' and grantee = 'authenticated') then
    raise exception 'delete_my_account must be executable by authenticated';
  end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'init_account_deletion'
               and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))) then
    raise exception 'init_account_deletion functions must not be executable by API roles';
  end if;
  if has_table_privilege('authenticated', 'init_account_deletion.storage_cleanup_queue', 'select') then
    raise exception 'the storage cleanup queue must not be readable by API roles';
  end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public' and p.proname = 'delete_my_account' and pronargs <> 0) then
    raise exception 'delete_my_account must take no arguments (nobody can name another person)';
  end if;
end;
$$;

-- Anonymous and unauthenticated callers ---------------------------------------------------------------------------
set local role anon;
do $$
begin
  perform public.delete_my_account();
  raise exception 'anon executed delete_my_account';
exception when insufficient_privilege then null;
end;
$$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub', '', true);
do $$
begin
  perform public.delete_my_account();
  raise exception 'an unauthenticated authenticated-role call deleted something';
exception when sqlstate '28000' then null;
end;
$$;

-- A bystander deleting themselves cannot touch anyone else ----------------------------------------------------------
select set_config('request.jwt.claim.sub', 'fa900000-0000-4000-8000-00000000000f', true);
do $$
begin
  if public.delete_my_account() is not true then raise exception 'the bystander should have been deleted'; end if;
  if public.delete_my_account() is not false then raise exception 'a second call should be a clean no-op'; end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from auth.users where id::text ~ 'a900000-0000-4000-8000-00000000000[a-f]$') <> 5 then
    raise exception 'deleting the bystander removed someone else';
  end if;
  if (select count(*) from public.profiles where id::text ~ 'a900000-0000-4000-8000-00000000000[a-f]$') <> 5 then
    raise exception 'deleting the bystander removed someone else''s profile';
  end if;
end;
$$;

-- Snapshot what must be untouched, then R deletes ---------------------------------------------------------------------
create temp table before_totals as
  select 'goals_a' k, count(*) n from public.goals where owner_id = 'ba900000-0000-4000-8000-00000000000b'
  union all select 'progress_a', count(*) from public.progress_entries where owner_id = 'ba900000-0000-4000-8000-00000000000b'
  union all select 'friend_ab_bc', count(*) from public.friendships where requester_id = 'ba900000-0000-4000-8000-00000000000b' and recipient_id = 'ca900000-0000-4000-8000-00000000000c'
  union all select 'ach_a', count(*) from public.user_achievements where user_id = 'ba900000-0000-4000-8000-00000000000b'
  union all select 'inv_a', count(*) from public.cosmetic_inventory where user_id = 'ba900000-0000-4000-8000-00000000000b'
  union all select 'grants_a', count(*) from public.reward_grants where user_id = 'ba900000-0000-4000-8000-00000000000b'
  union all select 'presence_a', count(*) from public.friend_presence where user_id = 'ba900000-0000-4000-8000-00000000000b'
  union all select 'devices_a', count(*) from public.friend_presence_devices where user_id = 'ba900000-0000-4000-8000-00000000000b'
  union all select 'dm_ab_unrelated', count(*) from public.direct_messages where conversation_id = 'd9100000-0000-4000-8000-000000000002'
  union all select 'contrib_g1_others', count(*) from public.commitment_contributions where challenge_id = '91000000-0000-4000-8000-000000000001' and user_id <> 'aa900000-0000-4000-8000-00000000000a'
  union all select 'contrib_g4_others', count(*) from public.commitment_contributions where challenge_id = '91000000-0000-4000-8000-000000000004' and user_id <> 'aa900000-0000-4000-8000-00000000000a';

set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa900000-0000-4000-8000-00000000000a', true);
do $$
begin
  if public.delete_my_account() is not true then raise exception 'R was not deleted'; end if;
  -- A retry after a lost response: the account is gone, the JWT still names it. Clean no-op.
  if public.delete_my_account() is not false then raise exception 'second call should return false'; end if;
end;
$$;
reset role;

-- Nothing refers to R anywhere. Foreign keys to profiles or auth.users in every schema, then every uuid and text
-- column in public, so a reference without a foreign key (or added later) is caught too.
do $$
declare
  r uuid := 'aa900000-0000-4000-8000-00000000000a';
  fk record;
  col record;
  hits bigint;
  scanned integer := 0;
begin
  for fk in
    select c.conrelid::regclass::text as tbl, a.attname as col
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any (c.conkey)
    where c.contype = 'f' and c.confrelid in ('public.profiles'::regclass, 'auth.users'::regclass)
  loop
    execute format('select count(*) from %s where %I = $1', fk.tbl, fk.col) into hits using r;
    scanned := scanned + 1;
    if hits <> 0 then raise exception 'FK scan: % rows in %.% still reference the deleted user', hits, fk.tbl, fk.col; end if;
  end loop;
  if scanned < 40 then raise exception 'FK scan looked at only % columns; the scan is not wide enough', scanned; end if;

  for col in
    select c.table_name, c.column_name, c.data_type
    from information_schema.columns c join information_schema.tables t using (table_schema, table_name)
    where c.table_schema = 'public' and t.table_type = 'BASE TABLE' and c.data_type in ('uuid', 'text')
  loop
    if col.data_type = 'uuid' then
      execute format('select count(*) from public.%I where %I = $1', col.table_name, col.column_name) into hits using r;
    else
      execute format('select count(*) from public.%I where %I like $1', col.table_name, col.column_name) into hits using '%' || r::text || '%';
    end if;
    if hits <> 0 then raise exception 'column scan: % rows in public.%.% mention the deleted user', hits, col.table_name, col.column_name; end if;
  end loop;

  if exists (select 1 from auth.users where id = r) or exists (select 1 from public.profiles where id = r) then
    raise exception 'the auth user or profile still exists';
  end if;
  if exists (select 1 from auth.refresh_tokens where user_id = r::text) then raise exception 'refresh tokens survived'; end if;
  if to_regclass('auth.sessions') is not null then
    if (select count(*) from auth.sessions where user_id = r) <> 0 then raise exception 'sessions survived'; end if;
    if (select count(*) from auth.sessions where user_id = 'ba900000-0000-4000-8000-00000000000b') <> 1 then raise exception 'another person''s session was removed'; end if;
  end if;
  if (select count(*) from auth.refresh_tokens where user_id = 'ba900000-0000-4000-8000-00000000000b') <> 1 then
    raise exception 'another person''s refresh token was removed';
  end if;
end;
$$;

-- Circles ----------------------------------------------------------------------------------------------------------------
do $$
begin
  -- O1: oldest admin (A) is the owner now, with a matching membership row.
  if (select owner_id from public.circles where id = 'c9000000-0000-4000-8000-000000000001') <> 'ba900000-0000-4000-8000-00000000000b' then
    raise exception 'O1 should pass to the admin';
  end if;
  if (select role from public.circle_members where circle_id = 'c9000000-0000-4000-8000-000000000001' and user_id = 'ba900000-0000-4000-8000-00000000000b') <> 'owner' then
    raise exception 'the new owner should hold the owner role';
  end if;
  if (select count(*) from public.circle_members where circle_id = 'c9000000-0000-4000-8000-000000000001') <> 2 then
    raise exception 'O1 should keep exactly its two other members';
  end if;
  -- O3: no admin, so the longest-standing member (B) inherits.
  if (select owner_id from public.circles where id = 'c9000000-0000-4000-8000-000000000003') <> 'ca900000-0000-4000-8000-00000000000c' then
    raise exception 'O3 should pass to the longest-standing member';
  end if;
  if (select role from public.circle_members where circle_id = 'c9000000-0000-4000-8000-000000000003' and user_id = 'ca900000-0000-4000-8000-00000000000c') <> 'owner' then
    raise exception 'O3 new owner should hold the owner role';
  end if;
  -- O2: empty, deleted; its image folder is queued for the Storage API (SQL cannot remove the file).
  if exists (select 1 from public.circles where id = 'c9000000-0000-4000-8000-000000000002') then raise exception 'empty circle O2 survived'; end if;
  if not exists (select 1 from init_account_deletion.storage_cleanup_queue
                 where bucket_id = 'circle-avatars' and path_prefix = 'c9000000-0000-4000-8000-000000000002/') then
    raise exception 'the deleted circle image folder was not queued for cleanup';
  end if;
  if exists (select 1 from init_account_deletion.storage_cleanup_queue where path_prefix like 'c9000000-0000-4000-8000-000000000001%') then
    raise exception 'a transferred circle''s images must not be queued';
  end if;
  -- K (A owns, R was a plain member): intact apart from R.
  if (select count(*) from public.circle_members where circle_id = 'c9000000-0000-4000-8000-000000000004') <> 2 then
    raise exception 'circle K should have A and B';
  end if;
  -- A request R decided is kept, with the decider anonymised.
  if (select decided_by from public.circle_join_requests where circle_id = 'c9000000-0000-4000-8000-000000000004' and user_id = 'da900000-0000-4000-8000-00000000000d') is not null then
    raise exception 'decided_by should be cleared';
  end if;
  if not exists (select 1 from public.circle_join_requests where circle_id = 'c9000000-0000-4000-8000-000000000001' and user_id = 'ea900000-0000-4000-8000-00000000000e' and status = 'pending') then
    raise exception 'a pending request from someone else was lost';
  end if;
end;
$$;

-- Commitments ----------------------------------------------------------------------------------------------------------------
do $$
begin
  -- G1 continues, creator handed to the new circle owner.
  if (select creator_id from public.group_challenges where id = '91000000-0000-4000-8000-000000000001') <> 'ba900000-0000-4000-8000-00000000000b' then
    raise exception 'G1 should pass to the new circle owner';
  end if;
  if pg_temp.cm_count('91000000-0000-4000-8000-000000000001') <> 2 then raise exception 'G1 should keep A and B'; end if;
  -- G2 continues, creator is the only other member; the pending invite now comes from them.
  if (select creator_id from public.group_challenges where id = '91000000-0000-4000-8000-000000000002') <> 'da900000-0000-4000-8000-00000000000d' then
    raise exception 'G2 should pass to its other member';
  end if;
  if (select invited_by from public.challenge_invitations where challenge_id = '91000000-0000-4000-8000-000000000002') <> 'da900000-0000-4000-8000-00000000000d' then
    raise exception 'G2 invitation should be re-attributed to the new creator';
  end if;
  -- G3 had nobody else: deleted, with its invitation.
  if exists (select 1 from public.group_challenges where id = '91000000-0000-4000-8000-000000000003') then raise exception 'G3 survived'; end if;
  if exists (select 1 from public.challenge_invitations where challenge_id = '91000000-0000-4000-8000-000000000003') then raise exception 'G3 invitation survived'; end if;
  -- G4 (A's): R's rows gone, the others' contributions stay and the total still computes.
  if pg_temp.cm_count('91000000-0000-4000-8000-000000000004') <> 2 then raise exception 'G4 should keep A and B'; end if;
  if (select coalesce(sum(value), 0) from public.commitment_contributions where challenge_id = '91000000-0000-4000-8000-000000000004') <> 600 then
    raise exception 'G4 contributions should be only B''s (R''s are removed from shared totals)';
  end if;
  if (select coalesce(sum(value), 0) from public.commitment_contributions where challenge_id = '91000000-0000-4000-8000-000000000001') <> 1600 then
    raise exception 'G1 contributions should be the two other members: expected 700 + 900 (A and B)';
  end if;
  begin
    perform init_authorization.commitment_total_for('91000000-0000-4000-8000-000000000001', null, true);
  exception when others then
    raise exception 'a surviving commitment no longer computes its total: %', sqlerrm;
  end;
end;
$$;

-- Feed, messages, rooms, the rest ----------------------------------------------------------------------------------------
do $$
declare
  e public.circle_activity_events;
begin
  select * into e from public.circle_activity_events where id = 'e9000000-0000-4000-8000-000000000001';
  if e.id is null then raise exception 'the circle-wide event should stay for the circle'; end if;
  if e.actor_id is not null or e.publisher_id is not null then raise exception 'the circle-wide event must carry no personal identifier'; end if;
  if exists (select 1 from public.circle_activity_events where id = 'e9000000-0000-4000-8000-000000000002') then raise exception 'a personal event survived'; end if;
  if not exists (select 1 from public.circle_activity_events where id = 'e9000000-0000-4000-8000-000000000003') then raise exception 'someone else''s event was deleted'; end if;
  if (select count(*) from public.circle_event_reactions where user_id = 'ba900000-0000-4000-8000-00000000000b') <> 2 then
    raise exception 'other people''s reactions should stay';
  end if;
  -- Encouragements to or from R are gone on both sides; the others' stay.
  if (select count(*) from public.circle_encouragements) <> 1 then raise exception 'only the encouragement between two other people should remain'; end if;
  -- Direct conversation with R is gone for both people, including the message A wrote; the unrelated one is whole.
  if exists (select 1 from public.direct_conversations where id = 'd9100000-0000-4000-8000-000000000001') then raise exception 'the conversation with R survived'; end if;
  if exists (select 1 from public.direct_messages where conversation_id = 'd9100000-0000-4000-8000-000000000001') then raise exception 'messages of the conversation survived'; end if;
  -- Focus rooms R hosted are gone; the room A hosts keeps A's events, loses R's.
  if exists (select 1 from public.focus_rooms where id = 'f9000000-0000-4000-8000-000000000001') then raise exception 'a hosted room survived'; end if;
  if not exists (select 1 from public.focus_rooms where id = 'f9000000-0000-4000-8000-000000000002') then raise exception 'A''s room was deleted'; end if;
  if (select count(*) from public.focus_room_events where room_id = 'f9000000-0000-4000-8000-000000000002') <> 1 then raise exception 'room events should keep only A''s'; end if;
  -- Blocks and friendships involving R are gone in both directions.
  if exists (select 1 from public.user_blocks) then raise exception 'a block survived'; end if;
  if (select count(*) from public.friendships) <> 1 then raise exception 'only the A-B friendship should remain'; end if;
  -- Storage: deleting SQL rows does not touch Storage objects (see header of 0025).
  if (select count(*) from storage.objects) <> 1 then raise exception 'unexpected storage object change'; end if;
end;
$$;

-- Everyone else's own data is untouched.
do $$
declare
  now_total record;
begin
  for now_total in
    select 'goals_a' k, count(*) n from public.goals where owner_id = 'ba900000-0000-4000-8000-00000000000b'
    union all select 'progress_a', count(*) from public.progress_entries where owner_id = 'ba900000-0000-4000-8000-00000000000b'
    union all select 'friend_ab_bc', count(*) from public.friendships where requester_id = 'ba900000-0000-4000-8000-00000000000b' and recipient_id = 'ca900000-0000-4000-8000-00000000000c'
    union all select 'ach_a', count(*) from public.user_achievements where user_id = 'ba900000-0000-4000-8000-00000000000b'
    union all select 'inv_a', count(*) from public.cosmetic_inventory where user_id = 'ba900000-0000-4000-8000-00000000000b'
    union all select 'grants_a', count(*) from public.reward_grants where user_id = 'ba900000-0000-4000-8000-00000000000b'
    union all select 'presence_a', count(*) from public.friend_presence where user_id = 'ba900000-0000-4000-8000-00000000000b'
    union all select 'devices_a', count(*) from public.friend_presence_devices where user_id = 'ba900000-0000-4000-8000-00000000000b'
    union all select 'dm_ab_unrelated', count(*) from public.direct_messages where conversation_id = 'd9100000-0000-4000-8000-000000000002'
    union all select 'contrib_g1_others', count(*) from public.commitment_contributions where challenge_id = '91000000-0000-4000-8000-000000000001' and user_id <> 'aa900000-0000-4000-8000-00000000000a'
    union all select 'contrib_g4_others', count(*) from public.commitment_contributions where challenge_id = '91000000-0000-4000-8000-000000000004' and user_id <> 'aa900000-0000-4000-8000-00000000000a'
  loop
    if now_total.n is distinct from (select b.n from before_totals b where b.k = now_total.k) or now_total.n = 0 then
      raise exception 'other people''s data changed or the check is vacuous: % (% rows)', now_total.k, now_total.n;
    end if;
  end loop;
end;
$$;

-- The creator-cascade is closed: deleting a profile row directly while it still creates a shared commitment is refused
-- rather than erasing the others' history.
do $$
begin
  begin
    delete from public.profiles where id = 'da900000-0000-4000-8000-00000000000d';
    raise exception 'a profile that creates a shared commitment was deleted without handing it over';
  exception when foreign_key_violation then null;
  end;
end;
$$;

rollback;
\echo 'account_deletion: all checks passed'
