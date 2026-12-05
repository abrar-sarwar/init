-- Notifications (migration 0032): privileges and RLS, the triggers (friend request and acceptance, circle join
-- request, direct message, commitment invitation, circle activity with circle preferences), blocks, switched-off
-- categories, dedupe, cooldown, the daily cap, quiet hours, device registration across accounts, read marks, the
-- sending side, pruning and account deletion. Run on a disposable local database only; everything rolls back.
begin;

create or replace function public._as(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(uid::text, ''), true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

create or replace function public._ok(cond boolean, label text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FAIL: %', label; end if;
  raise notice 'pass: %', label;
end $$;

create or replace function public._err(stmt text) returns text language plpgsql as $$
begin execute stmt; return null; exception when others then return sqlerrm; end $$;

create or replace function public._u(n integer) returns uuid language sql immutable as
  $$ select (lpad(n::text, 8, '0') || '-0b00-4000-8000-000000000031')::uuid $$;

-- Reads every notification as the database owner (API roles only see their own).
create or replace function public._n(recipient uuid, n_kind text)
returns setof public.notifications language sql security definer set search_path = '' as
  $$ select * from public.notifications n where n.user_id = recipient and (n_kind is null or n.kind = n_kind) $$;

-- 1 Ann, 2 Ben, 3 Cat, 4 Dan, 5 Eve, 6 Fay, 7 Gus, 8 Hal, 9 Ivy
insert into auth.users (id) select public._u(g) from generate_series(1, 9) g;
update public.profiles p set display_name = v.name
from (values (1, 'Ann'), (2, 'Ben'), (3, 'Cat'), (4, 'Dan'), (5, 'Eve'), (6, 'Fay'), (7, 'Gus'), (8, 'Hal'), (9, 'Ivy')) v(n, name)
where p.id = public._u(v.n);

-- 1. Privileges -------------------------------------------------------------------------------------------------------
do $$
begin
  perform public._as(public._u(1));
  perform public._ok(not has_table_privilege('public.notifications', 'insert')
    and not has_table_privilege('public.notifications', 'update')
    and not has_table_privilege('public.notifications', 'delete'), 'authenticated cannot write notifications directly');
  perform public._ok(not has_table_privilege('public.push_devices', 'insert')
    and not has_table_privilege('public.push_devices', 'update')
    and not has_table_privilege('public.push_devices', 'delete'), 'authenticated cannot write push devices directly');
  perform public._ok(public._err($q$insert into public.notifications (user_id, kind, category, title, link, dedupe_key)
    values ('$q$ || public._u(1) || $q$', 'milo', 'milo', 't', 'initapp://x', 'k')$q$) is not null,
    'a direct insert into notifications fails');
  perform public._ok(public._err('select * from public.claim_pending_notifications(10)') is not null,
    'authenticated cannot call claim_pending_notifications');
  perform public._ok(public._err($q$select public.init_enqueue_notification('$q$ || public._u(1) || $q$', 'milo', 't', 'b', 'initapp://x')$q$) is not null,
    'authenticated cannot call init_enqueue_notification');
  perform public._ok(public._err($q$select public.finish_notification_push('$q$ || public._u(1) || $q$', 'sent')$q$) is not null
    and public._err($q$select public.remove_push_device('ab')$q$) is not null
    and public._err('select public.prune_notifications()') is not null, 'authenticated cannot call the other sending functions');
  perform set_config('role', 'anon', true);
  perform public._ok(public._err('select * from public.notifications') is not null
    and public._err($q$select public.register_push_device(repeat('a', 64), 'sandbox', '1.0')$q$) is not null,
    'anon can neither read notifications nor register a device');
end $$;
reset role;
select public._ok(not has_function_privilege('anon', p.oid, 'execute') and not has_function_privilege('authenticated', p.oid, 'execute')
  and not has_function_privilege('public', p.oid, 'execute'), 'not callable by app roles: ' || p.proname)
from pg_proc p
where p.pronamespace = 'public'::regnamespace
  and p.proname in ('claim_pending_notifications', 'finish_notification_push', 'remove_push_device', 'prune_notifications',
                    'init_enqueue_notification');
-- Test-only stand-in. On a real Supabase stack the server role gets EXECUTE on new public functions from the
-- project's default privileges (ALTER DEFAULT PRIVILEGES ... IN SCHEMA public). scripts/db-test.sh drops and recreates
-- the public schema, which loses those defaults, so the grant they would make is made here.
do $$
declare p record;
begin
  if not has_function_privilege('service_role', 'public.claim_pending_notifications(integer)', 'execute') then
    for p in select oid::regprocedure as sig from pg_proc
             where pronamespace = 'public'::regnamespace
               and proname in ('claim_pending_notifications', 'finish_notification_push', 'remove_push_device', 'prune_notifications')
    loop
      execute format('grant execute on function %s to service_role', p.sig);
    end loop;
  end if;
end $$;

-- 2. Friend request and acceptance ------------------------------------------------------------------------------------
do $$
declare r public.notifications;
begin
  perform public._as(public._u(1));
  perform public._ok(public.change_friendship(public._u(2), 'request'), 'Ann requests Ben');
  reset role;
  select * into r from public._n(public._u(2), 'friend_request');
  perform public._ok(r.title = 'Ann sent you a friend request.' and r.body in ('Accept to see each other''s progress.', 'Say yes and you''ll see each other''s progress.')
    and r.link = 'initapp://friends' and r.category = 'social' and r.actor_id = public._u(1) and r.push_state = 'pending',
    'a friend request notifies the recipient with the agreed copy');
  perform public._ok(not exists (select 1 from public._n(public._u(1), null)), 'the requester is not notified of their own request');
  perform public._as(public._u(2));
  perform public._ok(public.change_friendship(public._u(1), 'accept'), 'Ben accepts');
  reset role;
  select * into r from public._n(public._u(1), 'friend_accepted');
  perform public._ok(r.title = 'Ben accepted your friend request.' and r.body = 'You can see each other''s progress now.' and r.actor_id = public._u(2)
    and r.category = 'social', 'acceptance notifies the requester');
end $$;
reset role;

-- 3. RLS: own history only ---------------------------------------------------------------------------------------------
do $$
begin
  perform public._as(public._u(2));
  perform public._ok((select count(*) from public.notifications) = 1
    and (select kind from public.notifications) = 'friend_request', 'Ben reads exactly his own notification');
  perform public._as(public._u(1));
  perform public._ok(not exists (select 1 from public.notifications where user_id = public._u(2)), 'Ann cannot read Ben''s notifications');
  perform public._as(public._u(3));
  perform public._ok(not exists (select 1 from public.notifications), 'a stranger reads nothing');
  -- The exact column list the iOS client selects.
  perform public._ok(public._err('select id, kind, category, title, body, link, actor_id, circle_id, dedupe_key, created_at, read_at '
    || 'from public.notifications order by created_at desc limit 100') is null, 'the client''s history query works');
end $$;
reset role;

-- 4. Devices: own rows, and a token moves with the account that signs in ---------------------------------------------
do $$
declare tok text := repeat('ab', 32);
begin
  perform public._as(public._u(1));
  perform public._ok(public.register_push_device(upper(tok), 'sandbox', '1.0 (42)'), 'Ann registers a device (token normalised)');
  perform public._ok(not public.register_push_device('not-hex', 'sandbox', '1.0'), 'a malformed token is refused');
  perform public._ok(not public.register_push_device(tok, 'staging', '1.0'), 'an unknown environment is refused');
  perform public._ok((select count(*) from public.push_devices) = 1 and (select token from public.push_devices) = tok, 'Ann sees her device');
  perform public._as(public._u(2));
  perform public._ok(not exists (select 1 from public.push_devices), 'Ben cannot see Ann''s device');
  perform public._ok(public.register_push_device(tok, 'production', '1.1'), 'Ben signs in on the same phone');
  perform public._ok((select count(*) from public.push_devices where token = tok) = 1, 'Ben now owns the token');
  perform public._as(public._u(1));
  perform public._ok(not exists (select 1 from public.push_devices), 'the token moved away from Ann');
  perform public._ok(not public.unregister_push_device(tok), 'Ann cannot unregister Ben''s device');
  perform public._as(public._u(2));
  perform public._ok(public.unregister_push_device(tok), 'Ben unregisters on sign-out');
  perform public._ok(not exists (select 1 from public.push_devices), 'the device row is gone');
  perform public._ok(public.register_push_device(tok, 'sandbox', '1.1'), 'Ben registers again for the send tests');
end $$;
reset role;

-- 5. Direct messages: never the text; a burst collapses ------------------------------------------------------------
do $$
declare conv uuid; r public.notifications;
begin
  perform public._as(public._u(1));
  conv := public.direct_conversation_with(public._u(2));
  perform public._ok(public.send_direct_message(conv, '00000001-0d00-4000-8000-000000000031', 'secret banana plans at 9'), 'Ann sends a message');
  perform public._ok(public.send_direct_message(conv, '00000002-0d00-4000-8000-000000000031', 'second banana'), 'Ann sends another');
  reset role;
  select * into r from public._n(public._u(2), 'direct_message');
  perform public._ok(r.title = 'Ann sent you a message.' and r.body = 'Tap to read it.' and r.link = 'initapp://messages'
    and r.category = 'social', 'a message notifies the other person');
  perform public._ok((select count(*) from public._n(public._u(2), 'direct_message')) = 1, 'a second message within 10 minutes collapses');
  perform public._ok(not exists (select 1 from public.notifications n where n.title ilike '%banana%' or n.body ilike '%banana%'),
    'message text never appears in any notification');
end $$;
reset role;

-- 6. Dedupe and cooldown -----------------------------------------------------------------------------------------------
do $$
declare first_id uuid;
begin
  first_id := public.init_enqueue_notification(public._u(3), 'achievement', 'You unlocked something', '', 'initapp://achievements',
    null, null, 'test:dedupe');
  perform public._ok(first_id is not null, 'the first notification is stored');
  update public.notifications set created_at = now() - interval '20 minutes' where id = first_id;
  perform public._ok(public.init_enqueue_notification(public._u(3), 'achievement', 'Again', '', 'initapp://achievements',
    null, null, 'test:dedupe') is null, 'the same dedupe key is stored once');
  perform public._ok(public.init_enqueue_notification(public._u(3), 'achievement', 'Another', '', 'initapp://achievements',
    null, null, 'test:dedupe-2') is not null, 'after the cooldown a new key is stored');
  perform public._ok(public.init_enqueue_notification(public._u(3), 'achievement', 'Third', '', 'initapp://achievements',
    null, null, 'test:dedupe-3') is null, 'the same kind about the same thing within 10 minutes collapses');
  perform public._ok(public.init_enqueue_notification(public._u(3), 'milo', 'Milo', '', 'initapp://home',
    null, null, 'test:other-kind') is not null, 'a different kind is not held back by the cooldown');
  perform public._ok(public.init_enqueue_notification(public._u(3), 'milo', 'Bad link', '', 'https://example.com',
    null, null, 'test:bad-link') is null, 'a link outside initapp:// is refused');
end $$;

-- 7. Blocks suppress, in both directions ---------------------------------------------------------------------------
insert into public.user_blocks (blocker_id, blocked_id) values (public._u(4), public._u(5));
do $$
begin
  perform public._ok(public.init_enqueue_notification(public._u(4), 'friend_request', 'Eve sent you a friend request', '',
    'initapp://friends', public._u(5), null, 'test:block-1') is null, 'the blocker is not notified about the blocked person');
  perform public._ok(public.init_enqueue_notification(public._u(5), 'friend_request', 'Dan sent you a friend request', '',
    'initapp://friends', public._u(4), null, 'test:block-2') is null, 'the blocked person is not notified about the blocker');
end $$;

-- 8. Categories switched off, and opt-in categories ------------------------------------------------------------------
do $$
begin
  perform public._as(public._u(5));
  insert into public.notification_preferences (user_id, social, circles, goal_reminders, milo, achievements, recommendations,
    daily_summary, weekly_summary, sensitive_previews, competitive, quiet_start_minute, quiet_end_minute, time_zone, reminder_frequency)
  values (public._u(5), false, true, true, true, true, false, false, true, false, false, 0, 0, 'Europe/Berlin', 'off')
  on conflict (user_id) do update set social = excluded.social;
  perform public._ok((select count(*) from public.notification_preferences) = 1, 'Eve upserts and reads her preferences');
  perform public._ok(public._err($q$insert into public.notification_preferences (user_id) values ('$q$ || public._u(6) || $q$')$q$) is not null,
    'nobody writes another person''s preferences');
  perform public._as(public._u(6));
  perform public._ok(not exists (select 1 from public.notification_preferences), 'Fay cannot read Eve''s preferences');
  reset role;
  perform public._ok(public.init_enqueue_notification(public._u(5), 'friend_accepted', 'Ann is in', '', 'initapp://friends',
    public._u(1), null, 'test:cat-social') is null, 'social switched off suppresses a social notification');
  perform public._ok(public.init_enqueue_notification(public._u(5), 'goal_reminder', 'Time for your goal', '', 'initapp://home',
    null, null, 'test:cat-reminder') is null, 'reminder frequency off suppresses goal reminders');
  perform public._ok(public.init_enqueue_notification(public._u(5), 'challenge_update', 'Circle did it', '', 'initapp://home',
    null, null, 'test:cat-circles') is not null, 'other categories still arrive');
  perform public._ok(public.init_enqueue_notification(public._u(6), 'milo', 'Try a walk', '', 'initapp://home',
    null, null, 'test:reco', 'recommendations') is null, 'recommendations are off without an explicit opt-in');
end $$;
reset role;

-- 9. Quiet hours -------------------------------------------------------------------------------------------------------
do $$
declare
  m integer := (extract(hour from now() at time zone 'UTC') * 60 + extract(minute from now() at time zone 'UTC'))::integer;
  r public.notifications;
begin
  insert into public.notification_preferences (user_id, quiet_start_minute, quiet_end_minute, time_zone)
  values (public._u(6), ((m + 1440 - 60) % 1440)::smallint, ((m + 60) % 1440)::smallint, 'UTC');
  perform public.init_enqueue_notification(public._u(6), 'achievement', 'Quiet test', '', 'initapp://home', null, null, 'test:quiet');
  select * into r from public._n(public._u(6), 'achievement');
  perform public._ok(r.deliver_after > now() + interval '50 minutes' and r.deliver_after <= now() + interval '61 minutes',
    'inside quiet hours the push waits until they end');
  update public.notification_preferences set quiet_start_minute = 300, quiet_end_minute = 300 where user_id = public._u(6);
  perform public.init_enqueue_notification(public._u(6), 'milo', 'Not quiet', '', 'initapp://home', null, null, 'test:not-quiet');
  select * into r from public._n(public._u(6), 'milo');
  perform public._ok(r.deliver_after = now(), 'start = end means no quiet hours');
  -- Eve: 00:00-00:00 in Berlin, also never quiet.
  perform public._ok((select deliver_after from public._n(public._u(5), 'challenge_update')) = now(), 'an empty range is never quiet in another time zone either');
end $$;

-- 10. Daily cap ---------------------------------------------------------------------------------------------------------
do $$
declare k text; i integer := 0;
begin
  foreach k in array array['goal_reminder', 'friend_request', 'friend_accepted', 'circle_invitation', 'circle_join_request',
    'circle_message', 'direct_message', 'shared_goal', 'accountability', 'focus_complete', 'weekly_summary', 'achievement', 'milestone']
  loop
    i := i + 1;
    perform public._ok(public.init_enqueue_notification(public._u(7), k, 'Cap test', '', 'initapp://home', null, null, 'cap:' || i) is not null,
      'cap row ' || i || ' is stored');
  end loop;
  perform public._ok((select count(*) from public._n(public._u(7), null) where push_state = 'pending') = 12
    and (select push_state from public._n(public._u(7), 'milestone')) = 'skipped',
    'past 12 a day the row stays in the history without a push');
end $$;

-- 11. Circle join requests go to the owner and admins ----------------------------------------------------------------
insert into public.circles (id, owner_id, name, visibility) values ('00000001-0c00-4000-8000-000000000031', public._u(1), 'Run club', 'request_only');
select set_config('request.jwt.claim.sub', public._u(1)::text, true);
insert into public.circle_members (circle_id, user_id, role) values
  ('00000001-0c00-4000-8000-000000000031', public._u(2), 'admin'),
  ('00000001-0c00-4000-8000-000000000031', public._u(6), 'member'),
  ('00000001-0c00-4000-8000-000000000031', public._u(8), 'member'),
  ('00000001-0c00-4000-8000-000000000031', public._u(9), 'member');
do $$
declare c uuid := '00000001-0c00-4000-8000-000000000031'; r public.notifications;
begin
  perform public._as(public._u(3));
  perform public.request_to_join_circle(c);
  reset role;
  select * into r from public._n(public._u(1), 'circle_join_request');
  perform public._ok(r.title = 'Someone asked to join Run club.' and r.body = 'Open the circle to answer.'
    and r.link = 'initapp://circle/' || c and r.circle_id = c and r.category = 'circles', 'the owner is asked');
  perform public._ok(exists (select 1 from public._n(public._u(2), 'circle_join_request')), 'the admin is asked');
  perform public._ok(not exists (select 1 from public._n(public._u(6), 'circle_join_request'))
    and not exists (select 1 from public._n(public._u(3), 'circle_join_request')), 'plain members and the requester are not');
end $$;

-- 12. Circle activity and circle preferences -------------------------------------------------------------------------
-- Ann (owner) default level; Ben (admin) default level; Fay 'all'; Hal muted; Ivy hides milestones.
insert into public.circle_notification_preferences (user_id, circle_id, level, hidden_kinds) values
  (public._u(6), '00000001-0c00-4000-8000-000000000031', 'all', '{}'),
  (public._u(8), '00000001-0c00-4000-8000-000000000031', 'muted', '{}'),
  (public._u(9), '00000001-0c00-4000-8000-000000000031', 'mentions_and_milestones', '{milestone_reached}');
insert into public.circle_activity_events (id, circle_id, kind, actor_id, publisher_id, idempotency_key, occurred_at, milestone_percent) values
  ('00000001-0e00-4000-8000-000000000031', '00000001-0c00-4000-8000-000000000031', 'milestone_reached', null, public._u(1), 'm50', now(), 50);
insert into public.circle_activity_events (id, circle_id, kind, actor_id, publisher_id, idempotency_key, occurred_at) values
  ('00000002-0e00-4000-8000-000000000031', '00000001-0c00-4000-8000-000000000031', 'member_completed_commitment', public._u(2), public._u(2), 'done-1', now()),
  ('00000003-0e00-4000-8000-000000000031', '00000001-0c00-4000-8000-000000000031', 'challenge_completed', null, public._u(1), 'cc-1', now());
do $$
declare r public.notifications;
begin
  select * into r from public._n(public._u(2), 'milestone');
  perform public._ok(r.title in ('Run club is halfway there.', 'Halfway there, together.') and r.body in ('Your circle is on a roll.', 'Your people are making progress.', 'Better together, apparently.') and r.category = 'circles'
    and r.link = 'initapp://circle/00000001-0c00-4000-8000-000000000031', 'a milestone reaches a default-level member');
  perform public._ok(r.progress = '{"done": 50, "total": 100, "label": "of the goal"}'::jsonb, 'a milestone carries the shared progress shown when expanded');
  perform public._ok(exists (select 1 from public._n(public._u(6), 'milestone')), 'a milestone reaches an all-level member');
  perform public._ok(not exists (select 1 from public._n(public._u(1), 'milestone')), 'the person who caused it is not notified');
  perform public._ok(not exists (select 1 from public._n(public._u(8), null)), 'a muted member gets nothing');
  perform public._ok(not exists (select 1 from public._n(public._u(9), 'milestone')), 'a hidden kind is respected');
  select * into r from public._n(public._u(6), 'accountability');
  perform public._ok(r.title in ('Ben just checked in.', 'Ben got one done.') and r.body in ('Your circle is active.', 'Your circle is moving today.', 'Your people are making progress.') and r.actor_id = public._u(2),
    'a check-in reaches an all-level member');
  perform public._ok(not exists (select 1 from public._n(public._u(1), 'accountability'))
    and not exists (select 1 from public._n(public._u(9), 'accountability'))
    and not exists (select 1 from public._n(public._u(2), 'accountability')),
    'a check-in does not reach mentions-and-milestones members or the actor');
  select * into r from public._n(public._u(9), 'challenge_update');
  perform public._ok(r.title = 'Run club did it.' and r.body in ('Everyone showed up.', 'That''s another one done.'), 'a finished challenge reaches a mentions-and-milestones member');
end $$;

-- 13. Commitment invitations; sensitive titles stay off the lock screen ----------------------------------------------
do $$
declare c uuid := '00000001-0c00-4000-8000-000000000031'; r public.notifications;
begin
  perform public._as(public._u(2));
  perform public._ok(public.create_group_commitment('00000001-0f00-4000-8000-000000000031', 'Morning reading', '', 'sideBySide', null, '{}', '{reading}',
      c, 0, 'overall', 1, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null), 'Ben starts a commitment');
  perform public._as(public._u(6));
  perform public._ok(public.create_group_commitment('00000002-0f00-4000-8000-000000000031', 'Lights out by 11', '', 'sideBySide', null, '{}', '{sleep}',
      c, 0, 'overall', 1, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null), 'Fay starts a sleep commitment');
  reset role;
  select * into r from public._n(public._u(1), 'circle_invitation') where link like '%00000001-0f00%';
  perform public._ok(r.title = 'You''re invited to Morning reading.' and r.body in ('Same goal. Different people.', 'Join in when you''re ready.')
    and r.link = 'initapp://commitment/00000001-0f00-4000-8000-000000000031' and r.category = 'circles', 'an invitee is notified');
  select * into r from public._n(public._u(1), 'circle_invitation') where link like '%00000002-0f00%';
  perform public._ok(r.title = 'You''re invited to a new commitment.', 'a sensitive commitment title is not shown');
  perform public._ok(not exists (select 1 from public.notifications n where n.title ilike '%lights out%'), 'the sensitive title appears nowhere');
end $$;
reset role;

-- 14. Read marks: own rows only --------------------------------------------------------------------------------------
do $$
declare mine uuid; theirs uuid;
begin
  select id into mine from public._n(public._u(2), 'friend_request');
  select id into theirs from public._n(public._u(1), 'friend_accepted');
  perform public._as(public._u(2));
  perform public._ok(public.mark_notifications_read(array[mine, theirs]) = 1, 'marking read touches only the caller''s rows');
  perform public._ok(public.mark_all_notifications_read() >= 1, 'mark all read');
  perform public._ok(not exists (select 1 from public.notifications where read_at is null), 'nothing unread is left');
  reset role;
  perform public._ok((select read_at from public.notifications where id = theirs) is null, 'Ann''s row is unchanged');
end $$;
reset role;

-- 15. Sending side ------------------------------------------------------------------------------------------------------
update public.notifications set deliver_after = now() - interval '1 minute' where push_state = 'pending';
set local role service_role;
do $$
declare r record; n integer := 0; dm uuid;
begin
  for r in select * from public.claim_pending_notifications(500) loop
    n := n + 1;
    if r.kind = 'direct_message' and r.user_id = public._u(2) then
      dm := r.id;
      perform public._ok(r.actor_name = 'Ann' and r.sensitive_previews = false
        and r.devices = jsonb_build_array(jsonb_build_object('token', repeat('ab', 32), 'environment', 'sandbox')),
        'a claimed row carries the actor name, the preview flag and the recipient''s devices');
    end if;
  end loop;
  perform public._ok(n > 10 and dm is not null, 'due pushes are claimed');
  perform public._ok(not exists (select 1 from public.claim_pending_notifications(500)), 'a claimed row is not handed out again at once');
  perform public._ok(public.finish_notification_push(dm, 'sent'), 'a push is finished');
  perform public._ok(not public.finish_notification_push(dm, 'failed'), 'and only once');
  perform public._ok(not public.finish_notification_push(dm, 'pending'), 'only final states are accepted');
  perform public._ok(public.remove_push_device(repeat('ab', 32)), 'a dead token is removed');
end $$;
reset role;

-- 16. A new block suppresses waiting pushes and hides the history -----------------------------------------------------
do $$
declare id1 uuid;
begin
  id1 := public.init_enqueue_notification(public._u(9), 'shared_goal', 'Ann shared a goal', '', 'initapp://home', public._u(1), null, 'test:later-block');
  insert into public.user_blocks (blocker_id, blocked_id) values (public._u(9), public._u(1));
  perform public._ok((select push_state from public.notifications where id = id1) = 'suppressed', 'blocking suppresses a waiting push');
  perform public._as(public._u(9));
  perform public._ok(not exists (select 1 from public.notifications where actor_id = public._u(1)), 'and hides it from the history');
end $$;
reset role;

-- 17. Pruning ----------------------------------------------------------------------------------------------------------
update public.notifications set created_at = now() - interval '61 days' where dedupe_key = 'test:dedupe';
set local role service_role;
select public._ok(public.prune_notifications() = 1, 'history older than 60 days is pruned');
reset role;

-- 18. Account deletion ------------------------------------------------------------------------------------------------
select public._as(public._u(1));
select public.register_push_device(repeat('cd', 32), 'sandbox', '1.0');
insert into public.notification_preferences (user_id) values (public._u(1));
select public.delete_my_account();
reset role;
do $$
declare u uuid := public._u(1);
begin
  perform public._ok(not exists (select 1 from public.notifications n where n.user_id = u or n.actor_id = u
      or n.dedupe_key like '%' || u || '%' or n.link like '%' || u || '%'), 'no notification names the deleted person');
  perform public._ok(not exists (select 1 from public.push_devices where user_id = u), 'their devices are gone');
  perform public._ok(not exists (select 1 from public.notification_preferences where user_id = u), 'their preferences are gone');
  perform public._ok(exists (select 1 from public._n(public._u(2), 'milestone')), 'circle-wide notifications of others stay');
end $$;

select 'notifications: all checks passed';
rollback;
