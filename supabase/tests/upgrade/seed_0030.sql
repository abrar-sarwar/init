-- Upgrade test, step 1 of 2 (Req 20: existing data survives migrations). NOT a standalone test: it is run by
-- scripts/db-upgrade-test.sh on a disposable database after migrations 0001-0030 only (the schema the friends beta
-- shipped on), and it COMMITS, so the remaining migrations (0031 onward) run over real rows. Then
-- supabase/tests/upgrade/verify_upgraded.sql checks what is left. Never run this against a shared or hosted database.
--
-- The people and what they had before the upgrade:
--   Ana  avatar is an old device path (file:///...), banner is a well-formed path in her own folder
--   Bao  avatar is an https URL (an early build stored public links)
--   Cy   avatar is a well-formed path in his own folder
--   Dee  avatar is a path in ANA's folder (not hers)
--   Eve  no pictures
-- Friendships: Ana-Bao (accepted), Ana-Eve (accepted), Ana-Cy (accepted, then Cy blocked Ana), Dee->Eve (pending,
-- and they blocked each other). Blocks: Cy blocks Ana; Bao blocks Cy; Dee and Eve block each other.
-- Circle "Morning runners": Ana owner, Bao member, Eve admin. Ana's goals: one shared with the circle (with manual,
-- Health and location check-ins), one private, one archived.

begin;

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
  ('a0000000-0001-4000-8000-0000000000a1', 'ana@example.com', now(), '{"display_name": "Ana"}'),
  ('b0000000-0002-4000-8000-0000000000b2', 'bao@example.com', now(), '{"display_name": "Bao"}'),
  ('c0000000-0003-4000-8000-0000000000c3', 'cy@example.com', now(), '{"display_name": "Cy"}'),
  ('d0000000-0004-4000-8000-0000000000d4', 'dee@example.com', now(), '{"display_name": "Dee"}'),
  ('e0000000-0005-4000-8000-0000000000e5', 'eve@example.com', now(), '{"display_name": "Eve"}');

update public.profiles set handle = 'ana_runs', bio = 'Morning runs', theme_id = 'matcha',
    interests = array['fitness', 'reading'], shows_milo_to_others = true,
    milo_appearance = '{"colorID": "peach"}',
    avatar_url = 'file:///var/mobile/Containers/Data/Application/5F1C/Documents/avatar.jpg',
    banner_url = 'a0000000-0001-4000-8000-0000000000a1/banner-abcdef1234.jpg'
  where id = 'a0000000-0001-4000-8000-0000000000a1';
update public.profiles set handle = 'bao_b',
    avatar_url = 'https://old-project.supabase.co/storage/v1/object/public/avatars/bao.jpg'
  where id = 'b0000000-0002-4000-8000-0000000000b2';
update public.profiles set handle = 'cy_c', avatar_url = 'c0000000-0003-4000-8000-0000000000c3/avatar-abcdef1234.jpg'
  where id = 'c0000000-0003-4000-8000-0000000000c3';
update public.profiles set handle = 'dee_d', avatar_url = 'a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg'
  where id = 'd0000000-0004-4000-8000-0000000000d4';
update public.profiles set handle = 'eve_e' where id = 'e0000000-0005-4000-8000-0000000000e5';

insert into public.friendships (requester_id, recipient_id, requested_at, accepted_at) values
  ('a0000000-0001-4000-8000-0000000000a1', 'b0000000-0002-4000-8000-0000000000b2', '2026-09-01T08:00:00Z', '2026-09-01T09:00:00Z'),
  ('e0000000-0005-4000-8000-0000000000e5', 'a0000000-0001-4000-8000-0000000000a1', '2026-09-02T08:00:00Z', '2026-09-02T09:00:00Z'),
  ('a0000000-0001-4000-8000-0000000000a1', 'c0000000-0003-4000-8000-0000000000c3', '2026-09-03T08:00:00Z', '2026-09-03T09:00:00Z'),
  ('d0000000-0004-4000-8000-0000000000d4', 'e0000000-0005-4000-8000-0000000000e5', '2026-09-04T08:00:00Z', null);

-- Before 0035 a block did not end a friendship, so these blocks leave Ana-Cy and Dee->Eve in place.
insert into public.user_blocks (blocker_id, blocked_id, created_at) values
  ('c0000000-0003-4000-8000-0000000000c3', 'a0000000-0001-4000-8000-0000000000a1', '2026-10-01T08:00:00Z'),
  ('b0000000-0002-4000-8000-0000000000b2', 'c0000000-0003-4000-8000-0000000000c3', '2026-10-02T08:00:00Z'),
  ('d0000000-0004-4000-8000-0000000000d4', 'e0000000-0005-4000-8000-0000000000e5', '2026-10-03T08:00:00Z'),
  ('e0000000-0005-4000-8000-0000000000e5', 'd0000000-0004-4000-8000-0000000000d4', '2026-10-04T08:00:00Z');

insert into public.circles (id, owner_id, name, tagline, visibility, focus_categories) values
  ('f0000000-0006-4000-8000-0000000000f6', 'a0000000-0001-4000-8000-0000000000a1', 'Morning runners', 'Before work',
   'invite_only', array['fitness']);
-- Before 0042 the owner admitted people directly (the consume trigger lets the owner write the row).
do $$ begin perform set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-0000000000a1', true); end $$;
insert into public.circle_members (circle_id, user_id, role) values
  ('f0000000-0006-4000-8000-0000000000f6', 'b0000000-0002-4000-8000-0000000000b2', 'member'),
  ('f0000000-0006-4000-8000-0000000000f6', 'e0000000-0005-4000-8000-0000000000e5', 'admin');
do $$ begin perform set_config('request.jwt.claim.sub', '', true); end $$;

insert into public.goals (id, owner_id, title, category, metric_kind, metric_unit_label, target_value, cadence, visibility,
                          tracking, is_archived, schedule, created_at) values
  ('90000000-0007-4000-8000-000000000071', 'a0000000-0001-4000-8000-0000000000a1', 'Run 3 times a week', 'fitness',
   'count', 'runs', 3, 'weekly', 'circles', 'automatic_when_authorized', false,
   '{"reminders": [{"hour": 7, "minute": 0}]}', '2026-09-01T07:00:00Z'),
  ('90000000-0007-4000-8000-000000000072', 'a0000000-0001-4000-8000-0000000000a1', 'Read 20 pages', 'reading',
   'count', 'pages', 20, 'daily', 'private', 'manual', false, null, '2026-09-01T07:00:00Z'),
  ('90000000-0007-4000-8000-000000000073', 'a0000000-0001-4000-8000-0000000000a1', 'Old plan', 'other',
   'completion', null, 1, 'daily', 'private', 'manual', true, null, '2026-08-01T07:00:00Z');
insert into public.goal_circle_shares (goal_id, circle_id) values
  ('90000000-0007-4000-8000-000000000071', 'f0000000-0006-4000-8000-0000000000f6');

insert into public.progress_entries (id, goal_id, owner_id, value, recorded_at, source, evidence, note) values
  ('80000000-0008-4000-8000-000000000081', '90000000-0007-4000-8000-000000000071', 'a0000000-0001-4000-8000-0000000000a1',
   1, '2026-11-02T07:30:00Z', 'manual', 'self_reported', 'Easy 5k'),
  ('80000000-0008-4000-8000-000000000082', '90000000-0007-4000-8000-000000000071', 'a0000000-0001-4000-8000-0000000000a1',
   1, '2026-11-03T07:30:00Z', 'health_kit', 'device_corroborated', null),
  ('80000000-0008-4000-8000-000000000083', '90000000-0007-4000-8000-000000000071', 'a0000000-0001-4000-8000-0000000000a1',
   1, '2026-11-04T07:30:00Z', 'location', 'attendance_detected', null),
  ('80000000-0008-4000-8000-000000000084', '90000000-0007-4000-8000-000000000072', 'a0000000-0001-4000-8000-0000000000a1',
   25, '2026-11-04T21:00:00Z', 'manual', 'self_reported', null);
insert into public.goal_period_completions (goal_id, owner_id, period_key, completed_at) values
  ('90000000-0007-4000-8000-000000000072', 'a0000000-0001-4000-8000-0000000000a1', 'd:2026-11-04', '2026-11-04T21:00:00Z');

insert into public.discovery_settings (user_id, by_email, by_phone) values
  ('a0000000-0001-4000-8000-0000000000a1', true, false),
  ('b0000000-0002-4000-8000-0000000000b2', false, true);

commit;
