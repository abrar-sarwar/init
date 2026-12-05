-- Upgrade test, step 2 of 2 (Req 20). Run by scripts/db-upgrade-test.sh after seed_0030.sql and then every later
-- migration. Checks that the rows people had before the upgrade are still there and consistent with what each
-- migration says it does to existing data. Rolls back. A failed check raises an error.

begin;

-- 1. Nothing was lost: every row the seed wrote is still there, unchanged where no migration meant to change it -----
do $$
declare
  ana constant uuid := 'a0000000-0001-4000-8000-0000000000a1';
begin
  if (select count(*) from auth.users) <> 5 or (select count(*) from public.profiles) <> 5 then
    raise exception 'upgrade lost accounts or profiles';
  end if;
  if not exists (
    select from public.profiles where id = ana and handle = 'ana_runs' and display_name = 'Ana' and bio = 'Morning runs'
      and theme_id = 'matcha' and interests = array['fitness', 'reading'] and shows_milo_to_others
      and milo_appearance = '{"colorID": "peach"}'::jsonb
  ) then
    raise exception 'Ana''s profile fields changed in the upgrade';
  end if;
  if (select array_agg(handle order by handle) from public.profiles)
     is distinct from array['ana_runs', 'bao_b', 'cy_c', 'dee_d', 'eve_e'] then
    raise exception 'handles changed in the upgrade';
  end if;

  if (select count(*) from public.circles) <> 1 or not exists (
    select from public.circles where id = 'f0000000-0006-4000-8000-0000000000f6' and owner_id = ana
      and name = 'Morning runners' and tagline = 'Before work' and visibility = 'invite_only'
  ) then
    raise exception 'the circle changed in the upgrade';
  end if;
  -- 0042 changed who may INSERT a membership; existing rows, including the admin row the owner wrote, are kept.
  if (select array_agg(role || ':' || user_id order by role) from public.circle_members
      where circle_id = 'f0000000-0006-4000-8000-0000000000f6')
     is distinct from array['admin:e0000000-0005-4000-8000-0000000000e5', 'member:b0000000-0002-4000-8000-0000000000b2',
                            'owner:a0000000-0001-4000-8000-0000000000a1'] then
    raise exception 'circle memberships changed in the upgrade';
  end if;

  if (select count(*) from public.goals where owner_id = ana) <> 3
    or not exists (select from public.goals where id = '90000000-0007-4000-8000-000000000071' and title = 'Run 3 times a week'
                   and metric_kind = 'count' and metric_unit_label = 'runs' and target_value = 3 and cadence = 'weekly'
                   and visibility = 'circles' and tracking = 'automatic_when_authorized' and not is_archived
                   and schedule = '{"reminders": [{"hour": 7, "minute": 0}]}'::jsonb)
    or not exists (select from public.goals where id = '90000000-0007-4000-8000-000000000073' and is_archived)
    or not exists (select from public.goals where id = '90000000-0007-4000-8000-000000000072' and visibility = 'private') then
    raise exception 'goals changed in the upgrade';
  end if;
  if (select count(*) from public.goal_circle_shares) <> 1 then
    raise exception 'goal shares changed in the upgrade';
  end if;
  if (select array_agg(source || ':' || evidence || ':' || value order by recorded_at) from public.progress_entries)
     is distinct from array['manual:self_reported:1', 'health_kit:device_corroborated:1', 'location:attendance_detected:1',
                            'manual:self_reported:25'] then
    raise exception 'check-ins changed in the upgrade';
  end if;
  if (select count(*) from public.goal_period_completions) <> 1 then
    raise exception 'period completions changed in the upgrade';
  end if;
  if (select array_agg(user_id::text || by_email || by_phone order by user_id) from public.discovery_settings)
     is distinct from array['a0000000-0001-4000-8000-0000000000a1truefalse', 'b0000000-0002-4000-8000-0000000000b2falsetrue'] then
    raise exception 'discovery settings changed in the upgrade (0045 changes functions only)';
  end if;
  -- 0041 adds the server copy of personal goals; the older goals table stays as it was and nothing is copied over.
  if (select count(*) from public.personal_goal_documents) <> 0 or (select count(*) from public.personal_progress_documents) <> 0 then
    raise exception '0041 was expected to start empty';
  end if;
end;
$$;

-- 2. Blocks are kept, with the 0033 name snapshot backfilled (empty where the other person had blocked back) ----------
do $$
begin
  if (select count(*) from public.user_blocks) <> 4 then
    raise exception 'blocks were lost in the upgrade';
  end if;
  if (select array_agg(blocker_id::text || '>' || blocked_id || '=' || coalesce(blocked_handle, '-') || '/'
                       || coalesce(blocked_display_name, '-') order by blocker_id)
      from public.user_blocks)
     is distinct from array[
       'b0000000-0002-4000-8000-0000000000b2>c0000000-0003-4000-8000-0000000000c3=cy_c/Cy',
       'c0000000-0003-4000-8000-0000000000c3>a0000000-0001-4000-8000-0000000000a1=ana_runs/Ana',
       'd0000000-0004-4000-8000-0000000000d4>e0000000-0005-4000-8000-0000000000e5=-/-',
       'e0000000-0005-4000-8000-0000000000e5>d0000000-0004-4000-8000-0000000000d4=-/-'] then
    raise exception 'block snapshots were not backfilled as 0033 describes: %',
      (select array_agg(blocker_id::text || '>' || blocked_id || '=' || coalesce(blocked_handle, '-') order by blocker_id)
       from public.user_blocks);
  end if;
  if (select array_agg(created_at order by blocker_id) from public.user_blocks)
     is distinct from array['2026-10-02T08:00:00Z', '2026-10-01T08:00:00Z', '2026-10-03T08:00:00Z',
                            '2026-10-04T08:00:00Z']::timestamptz[] then
    raise exception 'block dates changed in the upgrade';
  end if;
end;
$$;

-- 3. Pictures (0034): only well-formed paths in the person's own folder survive; everything else is cleared ------------
do $$
begin
  if (select array_agg(handle || '=' || coalesce(avatar_url, '-') || '|' || coalesce(banner_url, '-') order by handle)
      from public.profiles)
     is distinct from array[
       'ana_runs=-|a0000000-0001-4000-8000-0000000000a1/banner-abcdef1234.jpg', -- device path cleared, own banner kept
       'bao_b=-|-',                                                              -- https URL cleared
       'cy_c=c0000000-0003-4000-8000-0000000000c3/avatar-abcdef1234.jpg|-',     -- own path kept
       'dee_d=-|-',                                                              -- someone else's folder cleared
       'eve_e=-|-'] then
    raise exception 'pictures were not cleaned up as 0034 describes: %',
      (select array_agg(handle || '=' || coalesce(avatar_url, '-') || '|' || coalesce(banner_url, '-') order by handle)
       from public.profiles);
  end if;
  if not exists (select from pg_constraint where conname = 'profiles_avatar_path_own')
    or not exists (select from pg_constraint where conname = 'profiles_banner_path_own') then
    raise exception 'the picture path constraints are missing after the upgrade';
  end if;
end;
$$;

-- 4. Friendships (0035): a friendship that spanned a block ended; the others are untouched -----------------------------
do $$
begin
  if (select array_agg(requester_id::text || '>' || recipient_id || '@' || coalesce(accepted_at::text, 'pending')
                       order by requester_id)
      from public.friendships)
     is distinct from array[
       'a0000000-0001-4000-8000-0000000000a1>b0000000-0002-4000-8000-0000000000b2@' || '2026-09-01T09:00:00Z'::timestamptz,
       'e0000000-0005-4000-8000-0000000000e5>a0000000-0001-4000-8000-0000000000a1@' || '2026-09-02T09:00:00Z'::timestamptz] then
    raise exception 'friendships after the upgrade are not the two that no block spans: %',
      (select array_agg(requester_id::text || '>' || recipient_id order by requester_id) from public.friendships);
  end if;
end;
$$;

-- 5. What the app reads, as each person, after the upgrade -------------------------------------------------------------
set local role authenticated;

-- Ana: her two friends, by name, with the pictures that survived; nobody she was blocked by.
select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-0000000000a1', true);
do $$
begin
  if (select array_agg((person ->> 'handle') || ':' || status order by person ->> 'handle') from public.list_friend_connections())
     is distinct from array['bao_b:friends', 'eve_e:friends'] then
    raise exception 'Ana''s friend list after the upgrade is wrong';
  end if;
  if exists (select from public.list_friend_connections() where person ->> 'avatarURL' is not null) then
    raise exception 'a cleared picture is still offered';
  end if;
  if (select count(*) from public.my_blocked_people()) <> 0 then
    raise exception 'Ana blocked nobody, but her blocked list is not empty';
  end if;
  -- The owner still reads every one of her own check-ins, including Health and place ones.
  if (select count(*) from public.progress_entries) <> 4 then
    raise exception 'Ana cannot read all of her own check-ins after the upgrade';
  end if;
  if (select count(*) from public.goals) <> 3 then
    raise exception 'Ana cannot read all of her own goals after the upgrade';
  end if;
end;
$$;

-- Cy: his block on Ana, by the name she had when the upgrade ran.
select set_config('request.jwt.claim.sub', 'c0000000-0003-4000-8000-0000000000c3', true);
do $$
begin
  if (select array_agg(handle || '/' || display_name) from public.my_blocked_people()) is distinct from array['ana_runs/Ana'] then
    raise exception 'Cy''s blocked list after the upgrade is wrong';
  end if;
  if exists (select from public.list_friend_connections()) then
    raise exception 'Cy still has a friendship with someone he blocked';
  end if;
end;
$$;

-- Dee and Eve blocked each other: neither list names the other.
select set_config('request.jwt.claim.sub', 'd0000000-0004-4000-8000-0000000000d4', true);
do $$
begin
  if exists (select from public.my_blocked_people() where handle is not null or display_name is not null) then
    raise exception 'a mutual block revealed a name after the upgrade';
  end if;
end;
$$;

-- Bao, Ana's circle-mate: the goal she shared with the circle and its manual check-in, but not her Health or place
-- check-ins (0042), and none of her private goals.
select set_config('request.jwt.claim.sub', 'b0000000-0002-4000-8000-0000000000b2', true);
do $$
begin
  if (select array_agg(title) from public.goals where owner_id = 'a0000000-0001-4000-8000-0000000000a1')
     is distinct from array['Run 3 times a week'] then
    raise exception 'Bao does not see exactly the goal Ana shared with the circle';
  end if;
  if (select array_agg(source) from public.progress_entries) is distinct from array['manual'] then
    raise exception 'Bao sees check-ins he should not after the upgrade: %',
      (select array_agg(source) from public.progress_entries);
  end if;
end;
$$;

reset role;

-- 6. The rules added by the upgrade apply to the old rows from now on --------------------------------------------------
do $$
begin
  -- 0035: a new block ends an existing friendship.
  insert into public.user_blocks (blocker_id, blocked_id)
    values ('a0000000-0001-4000-8000-0000000000a1', 'e0000000-0005-4000-8000-0000000000e5');
  if exists (select from public.friendships where 'e0000000-0005-4000-8000-0000000000e5' in (requester_id, recipient_id)) then
    raise exception 'a block after the upgrade did not end the friendship';
  end if;
  -- 0033: and it is snapshotted.
  if not exists (select from public.user_blocks where blocker_id = 'a0000000-0001-4000-8000-0000000000a1'
                 and blocked_handle = 'eve_e' and blocked_display_name = 'Eve') then
    raise exception 'a block after the upgrade was not snapshotted';
  end if;
  -- 0034: an old-style picture can no longer be written.
  begin
    update public.profiles set avatar_url = 'https://example.com/x.jpg' where id = 'e0000000-0005-4000-8000-0000000000e5';
    raise exception 'an https picture was accepted after the upgrade';
  exception when check_violation then
    null;
  end;
end;
$$;

do $$ begin raise notice 'upgrade_0030_to_latest: all checks passed'; end $$;

rollback;
