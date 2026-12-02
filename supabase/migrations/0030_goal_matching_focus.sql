-- Goal matching and Focus Mode 2.0 (ADR 0021). NOT applied to any hosted project.
-- Rollback: drop the three tables, the helper, the RPC, and delete the nine focus achievement rows.

-- 1. Focus achievements ---------------------------------------------------------------------------
-- The same catalog rows the app evaluates (AchievementCatalog.focusDefinitions). The app test pins them row for row.
insert into public.achievement_definitions
  (id, version, title, detail, artwork_id, category, rarity, target, default_sharing, reward_id, window_start, window_end, server_eligible, health_derived)
values
  ('focus-five-hours', 1, 'Five Hours In', 'Focus for 5 hours in total.', 'hourglass-pod', 'productivity', 'common', 300, 'friends', null, null, null, false, false),
  ('deep-work', 1, 'Deep Work', 'Finish one focus session of 90 minutes or more.', 'owl-book', 'productivity', 'uncommon', 1, 'friends', null, null, null, false, false),
  ('focus-days', 1, 'Showing Up to Focus', 'Focus on seven different days.', 'vine-ladder', 'productivity', 'uncommon', 7, 'friends', null, null, null, false, false),
  ('academic-comeback', 1, 'Academic Comeback', 'Focus for 25 hours on study.', 'owl-book', 'productivity', 'uncommon', 1500, 'friends', null, null, null, false, false),
  ('focus-together', 1, 'Focus Together', 'Finish your first focus session with a friend.', 'pod-row', 'social', 'common', 1, 'friends', null, null, null, false, false),
  ('study-buddies', 1, 'Study Buddies', 'Finish five focus sessions with the same friend.', 'pod-row', 'social', 'uncommon', 5, 'friends', null, null, null, false, false),
  ('locked-in-together', 1, 'Locked In Together', 'Focus for 10 hours with friends.', 'hourglass-pod', 'social', 'uncommon', 600, 'friends', null, null, null, false, false),
  ('whole-pod', 1, 'The Whole Pod', 'Finish a focus session with every circle member who joined it.', 'pod-row', 'circle', 'uncommon', 1, 'friends', null, null, null, false, false),
  ('library-legends', 1, 'Library Legends', 'Study for 100 hours together with friends.', 'owl-book', 'social', 'uncommon', 6000, 'friends', null, null, null, false, false)
on conflict (id) do update set version = excluded.version, title = excluded.title, detail = excluded.detail,
  artwork_id = excluded.artwork_id, category = excluded.category, rarity = excluded.rarity, target = excluded.target,
  default_sharing = excluded.default_sharing, reward_id = excluded.reward_id, window_start = excluded.window_start,
  window_end = excluded.window_end, server_eligible = excluded.server_eligible, health_derived = excluded.health_derived
  where public.achievement_definitions.version <= excluded.version;

-- 2. Discoverable goal signals ---------------------------------------------------------------------
-- What other people may learn about a goal its owner chose to make discoverable: the area, a generic activity, a rough
-- size. Never the title, description, unit label or progress. Sensitive goals carry the area only.

create table public.goal_signals (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  goal_id uuid not null,
  domain text not null check (domain in
    ('fitness', 'study', 'programming', 'reading', 'writing', 'music', 'art', 'career', 'mindfulness', 'finance', 'general')),
  concepts text[] not null default '{}' check (cardinality(concepts) <= 4 and concepts <@ array[
    'running', 'cycling', 'swimming', 'walking', 'cardio', 'gym', 'muscle', 'calisthenics', 'strength', 'yoga', 'stretching',
    'basketball', 'soccer', 'tennis', 'climbing', 'studying', 'languages', 'learn-code', 'coding', 'reading', 'writing',
    'instrument', 'drawing', 'job-search', 'meditation', 'saving'
  ]::text[]),
  measure text not null default 'unknown' check (measure in ('completion', 'count', 'duration', 'quantity', 'unknown')),
  weekly_amount numeric check (weekly_amount is null or (weekly_amount >= 0 and weekly_amount < 1000000)),
  sessions_per_week numeric check (sessions_per_week is null or (sessions_per_week >= 0 and sessions_per_week <= 14)),
  is_sensitive boolean not null default false,
  published_at timestamptz not null default now(),
  constraint goal_signals_one_per_goal unique (owner_id, goal_id),
  -- A sensitive goal says what area it is in and nothing else.
  constraint goal_signals_sensitive_is_area_only check (
    not is_sensitive or (measure = 'unknown' and weekly_amount is null and sessions_per_week is null)
  )
);

create index goal_signals_owner_idx on public.goal_signals (owner_id);

alter table public.goal_signals enable row level security;

-- Who can see a signal: its owner; or a friend or someone who shares a circle, unless either has blocked the other.
create function init_authorization.can_see_goal_signal(owner uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select owner = (select auth.uid()) or (
    not init_authorization.is_blocked_with(owner)
    and (
      exists (
        select 1 from public.friendships f
        where f.accepted_at is not null
          and ((f.requester_id = owner and f.recipient_id = (select auth.uid()))
            or (f.recipient_id = owner and f.requester_id = (select auth.uid())))
      )
      or exists (
        select 1 from public.circle_members a
        join public.circle_members b on a.circle_id = b.circle_id
        where a.user_id = owner and b.user_id = (select auth.uid())
      )
    )
  );
$$;

revoke execute on function init_authorization.can_see_goal_signal(uuid) from public, anon;
grant execute on function init_authorization.can_see_goal_signal(uuid) to authenticated;

create policy "goal signals: owner, friends and circle-mates, not across blocks"
  on public.goal_signals for select to authenticated
  using (init_authorization.can_see_goal_signal(owner_id));
create policy "goal signals: people publish their own"
  on public.goal_signals for insert to authenticated with check (owner_id = (select auth.uid()));
create policy "goal signals: people change their own"
  on public.goal_signals for update to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "goal signals: people withdraw their own"
  on public.goal_signals for delete to authenticated using (owner_id = (select auth.uid()));

revoke all on table public.goal_signals from public, anon, authenticated;
grant select, insert, update, delete on table public.goal_signals to authenticated;

-- The signals the caller may see, each with how close the owner is. Security invoker: row-level security above and on
-- friendships and circle_members decides what comes back, so a blocked or unrelated person's signal is never returned.
create function public.discoverable_goal_signals()
returns table (
  id uuid, owner_id uuid, goal_id uuid, domain text, concepts text[], measure text, weekly_amount numeric,
  sessions_per_week numeric, is_sensitive boolean, published_at timestamptz, is_friend boolean, shared_circles uuid[]
)
language sql stable security invoker set search_path = ''
as $$
  select
    s.id, s.owner_id, s.goal_id, s.domain, s.concepts, s.measure, s.weekly_amount, s.sessions_per_week, s.is_sensitive, s.published_at,
    exists (
      select 1 from public.friendships f
      where f.accepted_at is not null
        and ((f.requester_id = s.owner_id and f.recipient_id = (select auth.uid()))
          or (f.recipient_id = s.owner_id and f.requester_id = (select auth.uid())))
    ) as is_friend,
    coalesce((
      select array_agg(a.circle_id)
      from public.circle_members a
      join public.circle_members b on a.circle_id = b.circle_id
      where a.user_id = s.owner_id and b.user_id = (select auth.uid())
    ), '{}') as shared_circles
  from public.goal_signals s
  where s.owner_id <> (select auth.uid())
  order by s.published_at desc
  limit 500;
$$;

revoke execute on function public.discoverable_goal_signals() from public, anon;
grant execute on function public.discoverable_goal_signals() to authenticated;

-- 3. Dismissed matches, private to the person ----------------------------------------------------------
create table public.match_dismissals (
  user_id uuid not null references auth.users (id) on delete cascade,
  match_key text not null check (char_length(match_key) between 1 and 120),
  dismissed_until timestamptz not null,
  created_at timestamptz not null default now(),
  primary key (user_id, match_key)
);

alter table public.match_dismissals enable row level security;
create policy "match dismissals: private to the person"
  on public.match_dismissals for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
revoke all on table public.match_dismissals from public, anon, authenticated;
grant select, insert, update, delete on table public.match_dismissals to authenticated;

-- 4. Finished focus sessions, private to the person (Wrapped and history across devices) -------------------
-- The id is chosen by the device from the person and the start time, so saving a session twice is one row.
create table public.focus_session_records (
  id uuid primary key,
  owner_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('quick', 'pomodoro', 'deep', 'stopwatch', 'shared')),
  started_at timestamptz not null,
  ended_at timestamptz not null check (ended_at >= started_at),
  focused_seconds integer not null check (focused_seconds between 0 and 86400),
  break_seconds integer not null default 0 check (break_seconds between 0 and 86400),
  environment text not null check (environment in ('cozyStudy', 'matchaCafe', 'rainyWindow', 'quietGarden', 'nightStudy', 'minimal')),
  room_id uuid,
  companion_count integer not null default 0 check (companion_count between 0 and 24),
  together_seconds integer not null default 0 check (together_seconds between 0 and 86400),
  completed_plan boolean not null default false,
  created_at timestamptz not null default now(),
  constraint focus_session_records_together_within check (together_seconds <= focused_seconds)
);

create index focus_session_records_owner_idx on public.focus_session_records (owner_id, started_at desc);
alter table public.focus_session_records enable row level security;
create policy "focus session records: private to the person"
  on public.focus_session_records for all to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
revoke all on table public.focus_session_records from public, anon, authenticated;
grant select, insert, update, delete on table public.focus_session_records to authenticated;

comment on table public.focus_session_records is
  'Only counts and times. Who was in the room, what the person was working on and which commitment it counted toward stay on the device.';
