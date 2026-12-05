-- 0032_notifications.sql
-- Notifications: push devices, per-person preferences, a persistent in-app history that doubles as the push
-- outbox, and the triggers that fill it. Additive. Not applied to any hosted database.
-- docs/NOTIFICATIONS_BACKEND.md describes the payload contract and the send-push Edge Function.
--
-- Rules:
--   * The app never writes notifications. Rows are made only by triggers through init_enqueue_notification(),
--     which skips blocked pairs and switched-off categories, collapses repeats (dedupe key, 10-minute cooldown),
--     caps pushes per day (rows past the cap stay in the history, without a push) and holds pushes until quiet
--     hours end.
--   * Titles and bodies never carry message text, health values or the title of a sensitive commitment.
--   * A person reads only their own history and their own devices. Device rows are written through RPCs only.
--   * The sending side (claim_pending_notifications, finish_notification_push, remove_push_device,
--     prune_notifications, init_enqueue_notification) is closed to anon and authenticated. Server tooling reaches it
--     through the project's default function privileges; no API role used by the app can call it.
--   * Account deletion: every row a person owns cascades from profiles; rows in other people's histories that name
--     the deleted person as actor are deleted before the profile goes (supabase/tests/account_deletion.sql scans
--     every text column for the deleted id).

create schema if not exists init_notifications;
revoke all on schema init_notifications from public, anon, authenticated;

-- 1. Tables -------------------------------------------------------------------------------------------------------

create table public.push_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  -- APNs device tokens are 32 bytes today (64 hex characters); Apple says not to rely on the length.
  token text not null unique check (token ~ '^[0-9a-f]{64,200}$'),
  environment text not null check (environment in ('sandbox', 'production')),
  platform text not null default 'ios' check (platform in ('ios')),
  app_version text check (app_version is null or char_length(app_version) <= 32),
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now()
);
create index push_devices_user_idx on public.push_devices (user_id);

create table public.notification_preferences (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  social boolean not null default true,
  circles boolean not null default true,
  goal_reminders boolean not null default true,
  milo boolean not null default true,
  achievements boolean not null default true,
  -- AI-powered suggestions are opt-in.
  recommendations boolean not null default false,
  daily_summary boolean not null default false,
  weekly_summary boolean not null default true,
  -- false: pushes about sensitive things show a generic text on the lock screen.
  sensitive_previews boolean not null default false,
  -- false: no comparative or competitive wording.
  competitive boolean not null default false,
  -- Minutes after local midnight. start = end means no quiet hours; start > end wraps midnight (22:00-08:00).
  quiet_start_minute smallint not null default 1320 check (quiet_start_minute between 0 and 1439),
  quiet_end_minute smallint not null default 480 check (quiet_end_minute between 0 and 1439),
  time_zone text not null default 'UTC' check (char_length(time_zone) between 1 and 64),
  reminder_frequency text not null default 'standard' check (reminder_frequency in ('off', 'gentle', 'standard')),
  updated_at timestamptz not null default now()
);

create trigger notification_preferences_set_updated_at
  before update on public.notification_preferences
  for each row execute function public.set_updated_at();

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null check (kind in (
    'goal_reminder', 'friend_request', 'friend_accepted', 'circle_invitation', 'circle_join_request', 'circle_message',
    'direct_message', 'shared_goal', 'accountability', 'focus_complete', 'weekly_summary', 'achievement', 'milestone',
    'challenge_update', 'milo')),
  category text not null check (category in (
    'social', 'circles', 'goals', 'milo', 'achievements', 'recommendations', 'summaries', 'focus')),
  title text not null check (char_length(title) between 1 and 80),
  body text not null default '' check (char_length(body) <= 180),
  link text not null check (link like 'initapp://%' and char_length(link) <= 200),
  actor_id uuid references public.profiles (id) on delete set null,
  circle_id uuid references public.circles (id) on delete cascade,
  dedupe_key text not null check (char_length(dedupe_key) between 1 and 200),
  created_at timestamptz not null default now(),
  read_at timestamptz,
  deliver_after timestamptz not null default now(),
  push_state text not null default 'pending' check (push_state in ('pending', 'sent', 'suppressed', 'failed', 'skipped')),
  push_attempted_at timestamptz,
  -- Shared progress for the expanded notification ("50 of 100, of the goal"): whole numbers only, never anything personal.
  progress jsonb check (progress is null or (
    jsonb_typeof(progress -> 'done') = 'number' and jsonb_typeof(progress -> 'total') = 'number'
    and (progress ->> 'total')::numeric between 1 and 10000 and (progress ->> 'done')::numeric between 0 and (progress ->> 'total')::numeric
    and char_length(coalesce(progress ->> 'label', '')) <= 40)),
  constraint notifications_dedupe unique (user_id, dedupe_key)
);
create index notifications_history_idx on public.notifications (user_id, created_at desc);
create index notifications_cooldown_idx on public.notifications (user_id, kind, created_at desc);
create index notifications_outbox_idx on public.notifications (deliver_after) where push_state = 'pending';
create index notifications_actor_idx on public.notifications (actor_id) where actor_id is not null;
create index notifications_circle_idx on public.notifications (circle_id) where circle_id is not null;

-- 2. Row level security and grants ---------------------------------------------------------------------------------

alter table public.push_devices enable row level security;
alter table public.notification_preferences enable row level security;
alter table public.notifications enable row level security;

revoke all on table public.push_devices from public, anon, authenticated;
revoke all on table public.notification_preferences from public, anon, authenticated;
revoke all on table public.notifications from public, anon, authenticated;

grant select on table public.push_devices to authenticated;
grant select, insert, update on table public.notification_preferences to authenticated;
grant select on table public.notifications to authenticated;

create policy "push devices: own rows" on public.push_devices for select to authenticated
  using (user_id = (select auth.uid()));

create policy "notification preferences: read own" on public.notification_preferences for select to authenticated
  using (user_id = (select auth.uid()));
create policy "notification preferences: create own" on public.notification_preferences for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy "notification preferences: change own" on public.notification_preferences for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- A block made after the fact also hides what the blocked person already caused.
create policy "notifications: recipient only" on public.notifications for select to authenticated
  using (
    user_id = (select auth.uid())
    and (actor_id is null or not init_authorization.is_blocked_with(actor_id))
  );

-- 3. Internal helpers ----------------------------------------------------------------------------------------------

create function init_notifications.category_for(kind text)
returns text
language sql immutable set search_path = ''
as $$
  select case
    when kind in ('friend_request', 'friend_accepted', 'direct_message', 'shared_goal') then 'social'
    when kind in ('circle_invitation', 'circle_join_request', 'circle_message', 'accountability', 'challenge_update',
                  'milestone') then 'circles'
    when kind = 'goal_reminder' then 'goals'
    when kind = 'focus_complete' then 'focus'
    when kind = 'weekly_summary' then 'summaries'
    when kind = 'achievement' then 'achievements'
    when kind = 'milo' then 'milo'
  end;
$$;

create function init_notifications.person_name(person uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select coalesce((select nullif(left(btrim(p.display_name), 40), '') from public.profiles p where p.id = person), 'Someone');
$$;

create function init_notifications.circle_name(circle uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select coalesce((select nullif(left(btrim(c.name), 40), '') from public.circles c where c.id = circle), 'Your circle');
$$;

revoke execute on function init_notifications.category_for(text) from public, anon, authenticated;
revoke execute on function init_notifications.person_name(uuid) from public, anon, authenticated;
revoke execute on function init_notifications.circle_name(uuid) from public, anon, authenticated;

-- 4. The one way a notification is made ---------------------------------------------------------------------------

-- Returns the new row's id, or null when nothing was stored (blocked, switched off, duplicate, cooling down, invalid).
create function public.init_enqueue_notification(
  p_user uuid, p_kind text, p_title text, p_body text, p_link text,
  p_actor uuid default null, p_circle uuid default null, p_dedupe_key text default null, p_category text default null,
  p_progress jsonb default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  cat text := coalesce(p_category, init_notifications.category_for(p_kind));
  prefs public.notification_preferences;
  has_prefs boolean;
  wanted boolean;
  zone text;
  q_start integer;
  q_end integer;
  local_now timestamp;
  minute_now integer;
  quiet_end timestamp;
  deliver timestamptz := now();
  state text := 'pending';
  new_id uuid;
begin
  if p_user is null or p_kind is null or cat is null or p_dedupe_key is null
     or p_link is null or p_link not like 'initapp://%' or btrim(coalesce(p_title, '')) = '' then
    return null;
  end if;
  -- Never notify people about their own actions.
  if p_actor is not null and p_actor = p_user then return null; end if;
  -- Never across a block, in either direction.
  if p_actor is not null and exists (
    select 1 from public.user_blocks b
    where (b.blocker_id = p_user and b.blocked_id = p_actor) or (b.blocker_id = p_actor and b.blocked_id = p_user)
  ) then
    return null;
  end if;

  select * into prefs from public.notification_preferences np where np.user_id = p_user;
  has_prefs := found;
  if not exists (select 1 from public.profiles p where p.id = p_user) then return null; end if;

  -- A missing row means the defaults.
  wanted := case cat
    when 'social' then not has_prefs or prefs.social
    when 'circles' then not has_prefs or prefs.circles
    when 'goals' then not has_prefs or (prefs.goal_reminders and prefs.reminder_frequency <> 'off')
    when 'focus' then not has_prefs or prefs.goal_reminders
    when 'milo' then not has_prefs or prefs.milo
    when 'achievements' then not has_prefs or prefs.achievements
    when 'recommendations' then has_prefs and prefs.recommendations
    when 'summaries' then case when p_dedupe_key like 'daily_summary:%'
                               then has_prefs and prefs.daily_summary
                               else not has_prefs or prefs.weekly_summary end
    else false
  end;
  if not coalesce(wanted, false) then return null; end if;

  -- Cooldown: the same kind about the same person or circle within 10 minutes collapses into the first.
  if exists (
    select 1 from public.notifications n
    where n.user_id = p_user and n.kind = p_kind
      and n.actor_id is not distinct from p_actor and n.circle_id is not distinct from p_circle
      and n.created_at > now() - interval '10 minutes'
  ) then
    return null;
  end if;

  -- Daily cap: past 12 pushes in a rolling day the row is still stored for the in-app history, without a push.
  if (select count(*) from public.notifications n
      where n.user_id = p_user and n.created_at > now() - interval '1 day'
        and n.push_state in ('pending', 'sent', 'failed')) >= 12 then
    state := 'skipped';
  end if;

  -- Quiet hours in the person's own time zone: hold the push until they end.
  zone := case when has_prefs and init_authorization.valid_time_zone(prefs.time_zone) then prefs.time_zone else 'UTC' end;
  q_start := case when has_prefs then prefs.quiet_start_minute else 1320 end;
  q_end := case when has_prefs then prefs.quiet_end_minute else 480 end;
  local_now := now() at time zone zone;
  minute_now := extract(hour from local_now)::integer * 60 + extract(minute from local_now)::integer;
  if q_start <> q_end and (
       (q_start < q_end and minute_now >= q_start and minute_now < q_end)
       or (q_start > q_end and (minute_now >= q_start or minute_now < q_end))
     ) then
    quiet_end := date_trunc('day', local_now) + make_interval(mins => q_end);
    if quiet_end <= local_now then quiet_end := quiet_end + interval '1 day'; end if;
    deliver := quiet_end at time zone zone;
  end if;

  insert into public.notifications (
    user_id, kind, category, title, body, link, actor_id, circle_id, dedupe_key, deliver_after, push_state, progress)
  values (
    p_user, p_kind, cat, left(btrim(p_title), 80), left(btrim(coalesce(p_body, '')), 180), left(p_link, 200),
    p_actor, p_circle, left(p_dedupe_key, 200), deliver, state, p_progress)
  on conflict (user_id, dedupe_key) do nothing
  returning id into new_id;
  return new_id;
end;
$$;
revoke execute on function public.init_enqueue_notification(uuid, text, text, text, text, uuid, uuid, text, text, jsonb)
  from public, anon, authenticated;

-- 5. Triggers ------------------------------------------------------------------------------------------------------

-- One of several ways to say the same thing, chosen from a stable seed (the event), so the same event always reads the
-- same and a run of similar events doesn't repeat word for word. Lines follow the client's NotificationVoice rules.
create function init_notifications.pick(variants text[], seed text)
returns text
language sql immutable set search_path = ''
as $$ select variants[1 + mod(abs(hashtext(seed)::bigint), cardinality(variants))] $$;
revoke execute on function init_notifications.pick(text[], text) from public, anon, authenticated;

-- Friend requests and acceptances. One request notification per person and day, whatever the retries.
create function init_notifications.on_friendship()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' and new.accepted_at is null then
    perform public.init_enqueue_notification(
      new.recipient_id, 'friend_request',
      init_notifications.person_name(new.requester_id) || ' sent you a friend request.',
      init_notifications.pick(array['Accept to see each other''s progress.',
        'Say yes and you''ll see each other''s progress.'], new.requester_id::text || new.recipient_id::text), 'initapp://friends', new.requester_id, null,
      'friend_request:' || new.requester_id || ':' || to_char(now() at time zone 'UTC', 'YYYY-MM-DD'));
  elsif tg_op = 'UPDATE' and old.accepted_at is null and new.accepted_at is not null then
    perform public.init_enqueue_notification(
      new.requester_id, 'friend_accepted',
      init_notifications.person_name(new.recipient_id) || ' accepted your friend request.',
      'You can see each other''s progress now.', 'initapp://friends', new.recipient_id, null,
      'friend_accepted:' || new.recipient_id);
  end if;
  return null;
end;
$$;
revoke execute on function init_notifications.on_friendship() from public, anon, authenticated;
create trigger friendships_notify
  after insert or update of accepted_at on public.friendships
  for each row execute function init_notifications.on_friendship();

-- A request to join goes to the circle's owner and admins. The title does not name the person.
create function init_notifications.on_circle_join_request()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  staff uuid;
begin
  if new.status <> 'pending' then return null; end if;
  for staff in
    select m.user_id from public.circle_members m
    where m.circle_id = new.circle_id and m.role in ('owner', 'admin') and m.user_id <> new.user_id
  loop
    perform public.init_enqueue_notification(
      staff, 'circle_join_request', 'Someone asked to join ' || init_notifications.circle_name(new.circle_id) || '.',
      'Open the circle to answer.', 'initapp://circle/' || new.circle_id, new.user_id, new.circle_id,
      'circle_join_request:' || new.id);
  end loop;
  return null;
end;
$$;
revoke execute on function init_notifications.on_circle_join_request() from public, anon, authenticated;
create trigger circle_join_requests_notify
  after insert on public.circle_join_requests
  for each row execute function init_notifications.on_circle_join_request();

-- A direct message. Never the message text.
create function init_notifications.on_direct_message()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  other uuid;
begin
  select case when c.user_low = new.sender_id then c.user_high else c.user_low end into other
  from public.direct_conversations c where c.id = new.conversation_id;
  if other is null then return null; end if;
  perform public.init_enqueue_notification(
    other, 'direct_message', init_notifications.person_name(new.sender_id) || ' sent you a message.',
    'Tap to read it.', 'initapp://messages', new.sender_id, null, 'direct_message:' || new.id);
  return null;
end;
$$;
revoke execute on function init_notifications.on_direct_message() from public, anon, authenticated;
create trigger direct_messages_notify
  after insert on public.direct_messages
  for each row execute function init_notifications.on_direct_message();

-- An invitation to a group commitment (a new one, or asked again after declining or leaving). The commitment's
-- title is used only when nothing about it is sensitive.
create function init_notifications.on_commitment_invitation()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  ch record;
  label text;
begin
  if new.status <> 'pending' then return null; end if;
  if tg_op = 'UPDATE' and old.status = 'pending' then return null; end if;
  select g.id, g.circle_id, g.title, g.detail, g.categories, g.sensitive_tags into ch
  from public.group_challenges g where g.id = new.challenge_id;
  if not found then return null; end if;
  if ch.categories && array['finance', 'habit_reduction', 'wellness', 'recovery', 'sleep']
     or cardinality(ch.sensitive_tags) > 0
     or (ch.title || ' ' || ch.detail) ~* '\m(weight|weights|lbs?|kgs?|pounds?|calories?|kcals?|fast|fasting|fasted|diet|dieting|bmi|waist|inches|body fat|sleep|drink|drinking|alcohol|sober|smoking|vape|vaping|debt|therapy|meds|medication)\M' then
    label := 'a new commitment';
  else
    label := coalesce(nullif(left(btrim(ch.title), 50), ''), 'a new commitment');
  end if;
  perform public.init_enqueue_notification(
    new.invitee_id, 'circle_invitation', 'You''re invited to ' || label || '.',
    init_notifications.pick(array['Same goal. Different people.', 'Join in when you''re ready.'], new.challenge_id::text),
    'initapp://commitment/' || new.challenge_id, new.invited_by, ch.circle_id,
    'circle_invitation:' || new.challenge_id
      || case when tg_op = 'UPDATE' then ':' || floor(extract(epoch from now()))::bigint else '' end);
  return null;
end;
$$;
revoke execute on function init_notifications.on_commitment_invitation() from public, anon, authenticated;
create trigger challenge_invitations_notify
  after insert or update of status on public.challenge_invitations
  for each row execute function init_notifications.on_commitment_invitation();

-- Circle activity, honouring each member's circle preferences (0016): muted -> nothing; mentions_and_milestones
-- (the default) -> milestones and finished challenges; all -> also check-ins, started challenges and new members.
-- The person who caused the event is never notified.
create function init_notifications.on_circle_activity()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  n_kind text;
  title text;
  body text;
  loud_only boolean;
  causer uuid := coalesce(new.actor_id, new.publisher_id);
  circle_label text := init_notifications.circle_name(new.circle_id);
  recipient uuid;
begin
  case new.kind
    when 'milestone_reached' then
      n_kind := 'milestone'; loud_only := false;
      body := init_notifications.pick(array['Your circle is on a roll.', 'Your people are making progress.',
        'Better together, apparently.'], new.id::text);
      title := case new.milestone_percent
        when 50 then init_notifications.pick(array[circle_label || ' is halfway there.',
          'Halfway there, together.'], new.id::text)
        when 100 then circle_label || ' reached the goal.'
        when 25 then circle_label || ' is a quarter of the way there.'
        when 75 then circle_label || ' is three quarters of the way there.'
        else circle_label || ' hit a milestone.' end;
    when 'challenge_completed' then
      n_kind := 'challenge_update'; loud_only := false; title := circle_label || ' did it.';
      body := init_notifications.pick(array['Everyone showed up.', 'That''s another one done.'], new.id::text);
    when 'member_completed_commitment' then
      n_kind := 'accountability'; loud_only := true;
      title := init_notifications.pick(array[init_notifications.person_name(new.actor_id) || ' just checked in.',
        init_notifications.person_name(new.actor_id) || ' got one done.'], new.id::text);
      body := init_notifications.pick(array['Your circle is active.', 'Your circle is moving today.',
        'Your people are making progress.'], new.id::text);
    when 'challenge_started' then
      n_kind := 'challenge_update'; loud_only := true;
      title := circle_label || ' started something new.'; body := 'Join in when you''re ready.';
    when 'member_joined' then
      n_kind := 'accountability'; loud_only := true;
      title := init_notifications.person_name(new.actor_id) || ' joined ' || circle_label || '.';
      body := 'Say hello when you get a chance.';
    else
      return null;
  end case;

  for recipient in
    select m.user_id
    from public.circle_members m
    left join public.circle_notification_preferences p on p.user_id = m.user_id and p.circle_id = m.circle_id
    where m.circle_id = new.circle_id
      and m.user_id is distinct from causer
      and coalesce(p.level, 'mentions_and_milestones') <> 'muted'
      and (not loud_only or coalesce(p.level, 'mentions_and_milestones') = 'all')
      and not (new.kind = any (coalesce(p.hidden_kinds, '{}')))
  loop
    perform public.init_enqueue_notification(
      recipient, n_kind, title, body, 'initapp://circle/' || new.circle_id, new.actor_id, new.circle_id,
      'circle_event:' || new.id, null,
      case when new.kind = 'milestone_reached' and new.milestone_percent between 1 and 100
        then jsonb_build_object('done', new.milestone_percent, 'total', 100, 'label', 'of the goal') end);
  end loop;
  return null;
end;
$$;
revoke execute on function init_notifications.on_circle_activity() from public, anon, authenticated;
create trigger circle_activity_events_notify
  after insert on public.circle_activity_events
  for each row execute function init_notifications.on_circle_activity();

-- A new block stops pushes already waiting between the two people.
create function init_notifications.on_block()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  update public.notifications n set push_state = 'suppressed'
  where n.push_state = 'pending'
    and ((n.user_id = new.blocker_id and n.actor_id = new.blocked_id)
      or (n.user_id = new.blocked_id and n.actor_id = new.blocker_id));
  return null;
end;
$$;
revoke execute on function init_notifications.on_block() from public, anon, authenticated;
create trigger user_blocks_suppress_notifications
  after insert on public.user_blocks
  for each row execute function init_notifications.on_block();

-- Account deletion: notifications in other people's histories that name this person (title, dedupe key) go too.
-- Their own rows, devices and preferences cascade from profiles.
create function init_notifications.on_profile_delete()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  delete from public.notifications n where n.actor_id = old.id;
  return old;
end;
$$;
revoke execute on function init_notifications.on_profile_delete() from public, anon, authenticated;
create trigger profiles_forget_notifications
  before delete on public.profiles
  for each row execute function init_notifications.on_profile_delete();

-- 6. App API -------------------------------------------------------------------------------------------------------

-- Registers this phone for the signed-in person. A token that belonged to another account (someone else signed in
-- on this phone before) moves to the caller. Keeps at most 10 devices per person.
create function public.register_push_device(p_token text, p_environment text, p_app_version text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  t text := lower(btrim(coalesce(p_token, '')));
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if t !~ '^[0-9a-f]{64,200}$' or p_environment not in ('sandbox', 'production') then return false; end if;
  insert into public.push_devices (user_id, token, environment, app_version)
  values (me, t, p_environment, nullif(left(btrim(coalesce(p_app_version, '')), 32), ''))
  on conflict (token) do update
    set user_id = excluded.user_id, environment = excluded.environment, app_version = excluded.app_version,
        last_seen_at = now();
  delete from public.push_devices d
  where d.user_id = me and d.id not in (
    select k.id from public.push_devices k where k.user_id = me order by k.last_seen_at desc limit 10);
  return true;
end;
$$;

-- Sign-out: forgets this phone for the caller only.
create function public.unregister_push_device(p_token text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  delete from public.push_devices d where d.user_id = me and d.token = lower(btrim(coalesce(p_token, '')));
  return found;
end;
$$;

create function public.mark_notifications_read(p_ids uuid[])
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  changed integer;
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  update public.notifications n set read_at = now()
  where n.user_id = me and n.read_at is null and n.id = any (coalesce(p_ids, '{}'));
  get diagnostics changed = row_count;
  return changed;
end;
$$;

create function public.mark_all_notifications_read()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  changed integer;
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  update public.notifications n set read_at = now() where n.user_id = me and n.read_at is null;
  get diagnostics changed = row_count;
  return changed;
end;
$$;

revoke execute on function public.register_push_device(text, text, text) from public, anon, authenticated;
revoke execute on function public.unregister_push_device(text) from public, anon, authenticated;
revoke execute on function public.mark_notifications_read(uuid[]) from public, anon, authenticated;
revoke execute on function public.mark_all_notifications_read() from public, anon, authenticated;
grant execute on function public.register_push_device(text, text, text) to authenticated;
grant execute on function public.unregister_push_device(text) to authenticated;
grant execute on function public.mark_notifications_read(uuid[]) to authenticated;
grant execute on function public.mark_all_notifications_read() to authenticated;

-- 7. Sending side (server tooling only) ----------------------------------------------------------------------------

-- Picks due pushes atomically (concurrent senders never get the same row), stamps the attempt, and returns each with
-- the recipient's devices and preview setting. A row stamped more than 5 minutes ago without an outcome is picked
-- again; a pending row older than a day is given up as skipped.
create function public.claim_pending_notifications(p_limit integer default 100)
returns table (
  id uuid, user_id uuid, kind text, category text, title text, body text, link text,
  actor_id uuid, actor_name text, circle_id uuid, circle_name text, dedupe_key text, created_at timestamptz,
  sensitive_previews boolean, devices jsonb, progress jsonb,
  -- For the picture on the notification (docs/NOTIFICATIONS.md, "Outside the app"): the person's profile picture when
  -- it's an HTTPS link, the circle's identity, and the storage path of its uploaded photo (send-push signs it for an
  -- hour). The people involved can already see all of these in the app.
  actor_avatar text, circle_art jsonb, circle_avatar_path text
)
language sql volatile security definer set search_path = ''
as $$
  with expired as (
    update public.notifications n set push_state = 'skipped'
    where n.push_state = 'pending' and n.created_at < now() - interval '1 day'
    returning n.id
  ),
  picked as (
    select n.id from public.notifications n
    where n.push_state = 'pending' and n.deliver_after <= now() and n.created_at >= now() - interval '1 day'
      and (n.push_attempted_at is null or n.push_attempted_at < now() - interval '5 minutes')
    order by n.deliver_after, n.created_at
    limit greatest(1, least(coalesce(p_limit, 100), 500))
    for update skip locked
  ),
  stamped as (
    update public.notifications n set push_attempted_at = now()
    from picked where n.id = picked.id
    returning n.*
  )
  select s.id, s.user_id, s.kind, s.category, s.title, s.body, s.link,
    s.actor_id, case when s.actor_id is not null then init_notifications.person_name(s.actor_id) end,
    s.circle_id, case when s.circle_id is not null then init_notifications.circle_name(s.circle_id) end,
    s.dedupe_key, s.created_at,
    coalesce((select np.sensitive_previews from public.notification_preferences np where np.user_id = s.user_id), false),
    coalesce((select jsonb_agg(jsonb_build_object('token', d.token, 'environment', d.environment) order by d.last_seen_at desc)
              from public.push_devices d where d.user_id = s.user_id), '[]'::jsonb),
    s.progress,
    (select p.avatar_url from public.profiles p
     where p.id = s.actor_id and p.avatar_url ~ '^https://[^/@[:space:]]+/' and length(p.avatar_url) <= 2048),
    (select jsonb_strip_nulls(jsonb_build_object('kind', c.identity_kind, 'emblem', c.emblem_id,
       'bg', c.background_color_id, 'fg', c.foreground_color_id, 'pattern', c.pattern_id, 'initials', c.initials))
     from public.circles c where c.id = s.circle_id),
    (select c.avatar_path from public.circles c where c.id = s.circle_id and c.identity_kind = 'image')
  from stamped s
  order by s.deliver_after, s.created_at;
$$;

create function public.finish_notification_push(p_id uuid, p_state text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  if p_state not in ('sent', 'failed', 'skipped', 'suppressed') then return false; end if;
  update public.notifications n set push_state = p_state where n.id = p_id and n.push_state = 'pending';
  return found;
end;
$$;

-- APNs said the token is gone (410, BadDeviceToken, Unregistered).
create function public.remove_push_device(p_token text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  delete from public.push_devices d where d.token = lower(btrim(coalesce(p_token, '')));
  return found;
end;
$$;

-- History is kept for 60 days.
create function public.prune_notifications()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  removed integer;
begin
  delete from public.notifications n where n.created_at < now() - interval '60 days';
  get diagnostics removed = row_count;
  return removed;
end;
$$;

revoke execute on function public.claim_pending_notifications(integer) from public, anon, authenticated;
revoke execute on function public.finish_notification_push(uuid, text) from public, anon, authenticated;
revoke execute on function public.remove_push_device(text) from public, anon, authenticated;
revoke execute on function public.prune_notifications() from public, anon, authenticated;
