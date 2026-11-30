-- 0001_initial_schema.sql
-- InIt — initial schema and row-level security (Phase 01).
--
-- Design notes
-- * Every table lives in `public`, has a UUID primary key, `created_at` / `updated_at` columns and
--   row level security enabled. The client only ever holds the anon/publishable key, so these
--   policies ARE the authorization boundary (docs/SECURITY.md, ADR 0006).
-- * Ownership columns reference `auth.users(id)`. Deleting an account cascades to its data.
-- * Enum-like columns are `text` with CHECK constraints that mirror the raw values of the
--   `InItCore` enums, written in snake_case (Swift `habitReduction` → SQL `habit_reduction`).
--   The Swift contract test in `Packages/InItKit/Tests/InItCoreTests/SupabaseSchemaContractTests.swift`
--   keeps the two in sync.
-- * Evidence classification is transparency metadata only. There is deliberately no weight
--   column: every entry counts in full toward progress (`EvidenceClassification.progressWeight`).
-- * Policies are granted to the `authenticated` role only. Anonymous clients see nothing.
-- * Table privileges are explicit and minimal: Supabase's default `GRANT ALL` is revoked on every
--   relation, and `authenticated` receives exactly the operations its policies cover. Views that
--   read without the caller's RLS (`public_profiles`) are SELECT-only for every API role.
-- * Helper predicates are `security definer` so policies on `circle_members` can consult
--   membership without recursing into their own policy.
-- * Profiles: the base table is owner-only. Other signed-in users read the `public_profiles`
--   view, which exposes exactly the surface docs/SECURITY.md permits (handle, display name, bio
--   and media the user uploaded) and nothing else.
-- * Circle admission: a `circle_members` row is written only by the circle owner, or by the user
--   themselves when they hold an approved join request. Approvals are consumed on join and cleared
--   when a membership ends, so a removed member needs a fresh approval to rejoin.

-- ---------------------------------------------------------------------------------------------
-- Shared trigger: keep updated_at current.
-- ---------------------------------------------------------------------------------------------

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

revoke execute on function public.set_updated_at() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- profiles — the account's profile (InItCore.UserProfile). Owner-only; see public_profiles.
-- ---------------------------------------------------------------------------------------------

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  handle text not null
    constraint profiles_handle_format check (handle ~ '^[A-Za-z0-9._]{3,30}$'),
  display_name text not null
    constraint profiles_display_name_length check (char_length(display_name) between 1 and 60),
  bio text
    constraint profiles_bio_length check (bio is null or char_length(bio) <= 500),
  avatar_url text,
  banner_url text,
  -- Owner-only preference; never part of the public surface.
  theme_id text,
  joined_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

comment on table public.profiles is
  'Profile of a user. Readable and writable by the owner only; other users read public_profiles.';

create unique index profiles_handle_lower_idx on public.profiles (lower(handle));

create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function public.set_updated_at();

-- Create a profile row for every new account so the app never meets a user without one.
-- The generated handle is a placeholder the user can change later; it never collides because it
-- is derived from the account id (`user_` + 12 hex characters, always within the handle rules).
-- Names coming from sign-up metadata are untrusted input: they are trimmed and truncated to the
-- `display_name` limit so a long or blank value can never violate a CHECK constraint and roll
-- back the sign-up transaction.
create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  metadata_name text;
begin
  metadata_name := coalesce(
    nullif(left(btrim(new.raw_user_meta_data ->> 'display_name'), 60), ''),
    nullif(left(btrim(new.raw_user_meta_data ->> 'full_name'), 60), '')
  );

  insert into public.profiles (id, handle, display_name)
  values (
    new.id,
    'user_' || left(replace(new.id::text, '-', ''), 12),
    coalesce(metadata_name, 'New member')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

revoke execute on function public.handle_new_auth_user() from public, anon, authenticated;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();

-- The public face of an account: exactly the fields docs/SECURITY.md allows other users to see.
-- The view is owned by the migration role and therefore reads the base table without the caller's
-- row level security; that is intentional and is why the column list is explicit and must stay
-- limited to handle, display name, bio and uploaded media. Do not add owner-only columns here and
-- do not `force row level security` on profiles.
create view public.public_profiles as
  select
    p.id,
    p.handle,
    p.display_name,
    p.bio,
    p.avatar_url,
    p.banner_url
  from public.profiles p;

comment on view public.public_profiles is
  'Public surface of a profile: handle, display name, bio and media only. Readable by any signed-in user.';

-- The view is a simple projection of one table, so Postgres treats it as automatically updatable:
-- an INSERT / UPDATE / DELETE through it would reach `profiles` with the VIEW OWNER's privileges and
-- therefore without the caller's row level security. Supabase's default privileges grant ALL on
-- new relations in `public` to the API roles, so the write privileges MUST be revoked explicitly,
-- including from `authenticated`. The view is read-only for every API role; writes go to the base
-- table, where the ownership policies apply.
revoke all on table public.public_profiles from public, anon, authenticated;
grant select on table public.public_profiles to authenticated;

-- ---------------------------------------------------------------------------------------------
-- goals — InItCore.Goal + GoalTarget (metric, value, cadence).
-- ---------------------------------------------------------------------------------------------

create table public.goals (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  title text not null
    constraint goals_title_length check (char_length(title) between 1 and 120),
  detail text
    constraint goals_detail_length check (detail is null or char_length(detail) <= 2000),
  -- InItCore.GoalCategory
  category text not null
    constraint goals_category_check check (category in (
      'fitness', 'sports', 'education', 'programming', 'technology', 'career', 'finance',
      'creative', 'music', 'reading', 'hobby', 'personal_projects', 'sleep', 'wellness',
      'habit_reduction', 'recovery', 'relationships', 'other'
    )),
  -- InItCore.GoalMetric (case name); unit label only applies to count/quantity.
  metric_kind text not null
    constraint goals_metric_kind_check check (metric_kind in ('count', 'duration', 'quantity', 'completion')),
  metric_unit_label text,
  -- Amount per cadence period in the metric's base unit (seconds for duration, 1 for completion).
  target_value double precision not null
    constraint goals_target_value_positive check (target_value > 0),
  -- InItCore.GoalCadence (case name); deadline only applies to `total`.
  cadence text not null
    constraint goals_cadence_check check (cadence in ('daily', 'weekly', 'total')),
  target_deadline timestamptz,
  -- InItCore.GoalVisibility. Private by default: sharing is an explicit, opt-in act.
  visibility text not null default 'private'
    constraint goals_visibility_check check (visibility in ('private', 'circles', 'public')),
  -- InItCore.TrackingPreference
  tracking text not null default 'manual'
    constraint goals_tracking_check check (tracking in ('manual', 'automatic_when_authorized')),
  start_date timestamptz not null default now(),
  is_archived boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint goals_metric_unit_label_check check (
    (metric_kind in ('count', 'quantity')
      and metric_unit_label is not null
      and char_length(metric_unit_label) between 1 and 40)
    or (metric_kind in ('duration', 'completion') and metric_unit_label is null)
  ),
  constraint goals_completion_target_check check (metric_kind <> 'completion' or target_value = 1),
  constraint goals_deadline_requires_total check (cadence = 'total' or target_deadline is null)
);

comment on table public.goals is 'A personal ambition the user is pursuing. Private unless the owner shares it.';
comment on column public.goals.visibility is
  'private: owner only. circles: members of circles listed in goal_circle_shares. public: any authenticated user.';

create index goals_owner_id_idx on public.goals (owner_id, is_archived);
create index goals_public_idx on public.goals (created_at desc) where visibility = 'public' and not is_archived;

create trigger goals_set_updated_at
  before update on public.goals
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------------------------
-- progress_entries — InItCore.ProgressEntry.
-- ---------------------------------------------------------------------------------------------

create table public.progress_entries (
  id uuid primary key default gen_random_uuid(),
  goal_id uuid not null references public.goals (id) on delete cascade,
  -- Denormalised from goals.owner_id so ownership policies stay a single column comparison.
  owner_id uuid not null references auth.users (id) on delete cascade,
  -- Amount in the goal metric's base unit.
  value double precision not null,
  recorded_at timestamptz not null default now(),
  -- InItCore.ProgressSource (case name); integration name only applies to `integration`.
  source text not null default 'manual'
    constraint progress_entries_source_check check (source in ('manual', 'timer', 'health_kit', 'motion', 'location', 'integration')),
  source_integration_name text,
  -- InItCore.EvidenceClassification. Transparency metadata only; never discounts progress.
  evidence text not null default 'self_reported'
    constraint progress_entries_evidence_check check (evidence in (
      'device_corroborated', 'inferred', 'self_reported', 'unconfirmed'
    )),
  note text
    constraint progress_entries_note_length check (note is null or char_length(note) <= 1000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint progress_entries_integration_name_check check (
    (source = 'integration') = (source_integration_name is not null)
  )
);

comment on table public.progress_entries is
  'A single unit of progress toward a goal. Evidence describes how it was corroborated, not whether it counts.';

create index progress_entries_goal_recorded_idx on public.progress_entries (goal_id, recorded_at desc);
create index progress_entries_owner_recorded_idx on public.progress_entries (owner_id, recorded_at desc);

create trigger progress_entries_set_updated_at
  before update on public.progress_entries
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------------------------
-- circles — InItCore.Circle. member_count is derived (see circle_member_count()).
-- ---------------------------------------------------------------------------------------------

create table public.circles (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  name text not null
    constraint circles_name_length check (char_length(name) between 1 and 80),
  tagline text
    constraint circles_tagline_length check (tagline is null or char_length(tagline) <= 160),
  -- InItCore.CircleVisibility. Private by default.
  visibility text not null default 'private'
    constraint circles_visibility_check check (visibility in ('private', 'public', 'request_only', 'invite_only')),
  -- InItCore.GoalCategory values the circle focuses on.
  focus_categories text[] not null default '{}'
    constraint circles_focus_categories_check check (focus_categories <@ array[
      'fitness', 'sports', 'education', 'programming', 'technology', 'career', 'finance',
      'creative', 'music', 'reading', 'hobby', 'personal_projects', 'sleep', 'wellness',
      'habit_reduction', 'recovery', 'relationships', 'other'
    ]::text[]),
  message_of_the_day text
    constraint circles_motd_length check (message_of_the_day is null or char_length(message_of_the_day) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

comment on table public.circles is 'A group of people pursuing goals together.';
comment on column public.circles.visibility is
  'private: invite-only, not discoverable. public: discoverable. request_only: discoverable, joining requires approval. '
  'In Phase 01 every admission goes through the owner or an approved join request; self-service joining of public '
  'circles is a Phase 02 decision.';

create index circles_owner_id_idx on public.circles (owner_id);
create index circles_discoverable_idx on public.circles (created_at desc) where visibility <> 'private';

create trigger circles_set_updated_at
  before update on public.circles
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------------------------
-- circle_members — who belongs to which circle, and in what role.
-- ---------------------------------------------------------------------------------------------

create table public.circle_members (
  id uuid primary key default gen_random_uuid(),
  circle_id uuid not null references public.circles (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  role text not null default 'member'
    constraint circle_members_role_check check (role in ('owner', 'admin', 'member')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint circle_members_unique_membership unique (circle_id, user_id)
);

comment on table public.circle_members is
  'Membership rows. The owner row is created automatically when a circle is inserted. '
  'Other rows are written only by the circle owner or by a user holding an approved join request.';

create index circle_members_user_id_idx on public.circle_members (user_id);
create index circle_members_circle_id_idx on public.circle_members (circle_id);

create trigger circle_members_set_updated_at
  before update on public.circle_members
  for each row execute function public.set_updated_at();

-- The creator of a circle is always its first member, in the `owner` role.
create or replace function public.handle_new_circle()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.circle_members (circle_id, user_id, role)
  values (new.id, new.owner_id, 'owner')
  on conflict (circle_id, user_id) do update set role = 'owner';
  return new;
end;
$$;

revoke execute on function public.handle_new_circle() from public, anon, authenticated;

create trigger on_circle_created
  after insert on public.circles
  for each row execute function public.handle_new_circle();

-- A membership row identifies one user in one circle for its whole life. Updates may change the
-- role only; re-pointing a row at another user or circle would be admission without approval.
create or replace function public.guard_circle_member_identity()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.circle_id <> old.circle_id or new.user_id <> old.user_id then
    raise exception 'circle_members.circle_id and circle_members.user_id are immutable'
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

revoke execute on function public.guard_circle_member_identity() from public, anon, authenticated;

create trigger circle_members_guard_identity
  before update on public.circle_members
  for each row execute function public.guard_circle_member_identity();

-- ---------------------------------------------------------------------------------------------
-- circle_join_requests — pending/approved/declined requests to join a request_only circle.
-- ---------------------------------------------------------------------------------------------

create table public.circle_join_requests (
  id uuid primary key default gen_random_uuid(),
  circle_id uuid not null references public.circles (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  status text not null default 'pending'
    constraint circle_join_requests_status_check check (status in ('pending', 'approved', 'declined')),
  message text
    constraint circle_join_requests_message_length check (message is null or char_length(message) <= 500),
  decided_by uuid references auth.users (id) on delete set null,
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint circle_join_requests_unique_request unique (circle_id, user_id),
  -- decided_by is not required to stay set: it becomes null if the decider deletes their account.
  constraint circle_join_requests_decision_check check (
    (status = 'pending' and decided_by is null and decided_at is null)
    or (status in ('approved', 'declined') and decided_at is not null)
  )
);

comment on table public.circle_join_requests is
  'A request to join a request_only circle. An approved request lets the requester insert their own '
  'circle_members row exactly once: the request is deleted when the membership is created, and any '
  'request for the pair is deleted when the membership ends.';

create index circle_join_requests_circle_status_idx on public.circle_join_requests (circle_id, status);
create index circle_join_requests_user_id_idx on public.circle_join_requests (user_id);

create trigger circle_join_requests_set_updated_at
  before update on public.circle_join_requests
  for each row execute function public.set_updated_at();

-- A request is about one user and one circle for its whole life, and a decision is stamped when it
-- is made. Deciders only choose the status; the audit columns are filled here.
create or replace function public.guard_circle_join_request_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.circle_id <> old.circle_id or new.user_id <> old.user_id then
    raise exception 'circle_join_requests.circle_id and circle_join_requests.user_id are immutable'
      using errcode = 'check_violation';
  end if;
  -- The only legal change is a single decision: pending -> approved | declined. Completed decisions
  -- are final, and deciders can never rewrite what the requester wrote.
  if new.message is distinct from old.message then
    raise exception 'circle_join_requests.message is immutable' using errcode = 'check_violation';
  end if;
  if new.status = old.status then
    new.decided_by := old.decided_by;
    new.decided_at := old.decided_at;
    return new;
  end if;
  if old.status <> 'pending' or new.status not in ('approved', 'declined') then
    raise exception 'a join request can only move from pending to approved or declined'
      using errcode = 'check_violation';
  end if;
  new.decided_by := (select auth.uid());
  new.decided_at := now();
  return new;
end;
$$;

revoke execute on function public.guard_circle_join_request_update() from public, anon, authenticated;

create trigger circle_join_requests_guard_update
  before update on public.circle_join_requests
  for each row execute function public.guard_circle_join_request_update();

-- Consume the approval the moment it is used: once a membership row exists for the pair, the
-- request has done its job and must not be reusable later.
create or replace function public.consume_circle_join_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  consumed integer;
begin
  -- DELETE takes the row lock, so a concurrent revocation either happens first (nothing left to
  -- consume, and the self-join below is rejected) or waits and finds the row gone.
  delete from public.circle_join_requests r
  where r.circle_id = new.circle_id
    and r.user_id = new.user_id
    and r.status = 'approved';
  get diagnostics consumed = row_count;

  if consumed = 0
     and new.role <> 'owner'
     and not exists (
       select 1 from public.circles c
       where c.id = new.circle_id and c.owner_id = (select auth.uid())
     ) then
    raise exception 'no approved join request to consume for this membership'
      using errcode = 'insufficient_privilege';
  end if;

  -- Any other request for the pair (pending or declined) has served its purpose.
  delete from public.circle_join_requests r
  where r.circle_id = new.circle_id
    and r.user_id = new.user_id;
  return new;
end;
$$;

revoke execute on function public.consume_circle_join_request() from public, anon, authenticated;

create trigger circle_members_consume_join_request
  after insert on public.circle_members
  for each row execute function public.consume_circle_join_request();

-- When a membership ends (the member leaves or is removed), drop any request for the pair so a
-- stale approval can never let the user back in without a fresh decision.
create or replace function public.clear_circle_join_requests()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.circle_join_requests r
  where r.circle_id = old.circle_id
    and r.user_id = old.user_id;
  return old;
end;
$$;

revoke execute on function public.clear_circle_join_requests() from public, anon, authenticated;

create trigger circle_members_clear_join_requests
  after delete on public.circle_members
  for each row execute function public.clear_circle_join_requests();

-- ---------------------------------------------------------------------------------------------
-- goal_circle_shares — which circles a goal with visibility = 'circles' is shared with.
-- ---------------------------------------------------------------------------------------------

create table public.goal_circle_shares (
  id uuid primary key default gen_random_uuid(),
  goal_id uuid not null references public.goals (id) on delete cascade,
  circle_id uuid not null references public.circles (id) on delete cascade,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint goal_circle_shares_unique_share unique (goal_id, circle_id)
);

comment on table public.goal_circle_shares is
  'Sharing grants. Only takes effect while the goal''s visibility is ''circles''.';

create index goal_circle_shares_circle_id_idx on public.goal_circle_shares (circle_id);

create trigger goal_circle_shares_set_updated_at
  before update on public.goal_circle_shares
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------------------------
-- Helper predicates used by policies.
-- `security definer` lets them read circles / circle_members / goal_circle_shares without
-- triggering the caller's row level security, which avoids policy recursion. They only ever answer
-- questions about the calling user (auth.uid()), so they leak nothing.
-- ---------------------------------------------------------------------------------------------

create or replace function public.is_circle_owner(target_circle_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.circles c
    where c.id = target_circle_id
      and c.owner_id = (select auth.uid())
  );
$$;

create or replace function public.is_circle_member(target_circle_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.circle_members m
    where m.circle_id = target_circle_id
      and m.user_id = (select auth.uid())
  );
$$;

create or replace function public.is_circle_admin(target_circle_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.circle_members m
    where m.circle_id = target_circle_id
      and m.user_id = (select auth.uid())
      and m.role in ('owner', 'admin')
  );
$$;

create or replace function public.is_goal_shared_with_me(target_goal_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.goal_circle_shares s
    join public.goals g on g.id = s.goal_id
    join public.circle_members m on m.circle_id = s.circle_id
    where s.goal_id = target_goal_id
      and g.visibility = 'circles'
      and m.user_id = (select auth.uid())
  );
$$;

create or replace function public.can_view_goal(target_goal_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.goals g
    where g.id = target_goal_id
      and (
        g.owner_id = (select auth.uid())
        or g.visibility = 'public'
        or (g.visibility = 'circles' and public.is_goal_shared_with_me(g.id))
      )
  );
$$;

-- Member count for a circle the caller is allowed to see (member, owner, or discoverable circle).
-- Returns null otherwise, so nothing is learned about private circles.
create or replace function public.circle_member_count(target_circle_id uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when exists (
      select 1
      from public.circles c
      where c.id = target_circle_id
        and (
          c.visibility <> 'private'
          or c.owner_id = (select auth.uid())
          or public.is_circle_member(c.id)
        )
    )
    then (select count(*)::integer from public.circle_members m where m.circle_id = target_circle_id)
    else null
  end;
$$;

revoke execute on function public.is_circle_owner(uuid) from public, anon;
revoke execute on function public.is_circle_member(uuid) from public, anon;
revoke execute on function public.is_circle_admin(uuid) from public, anon;
revoke execute on function public.is_goal_shared_with_me(uuid) from public, anon;
revoke execute on function public.can_view_goal(uuid) from public, anon;
revoke execute on function public.circle_member_count(uuid) from public, anon;
grant execute on function public.is_circle_owner(uuid) to authenticated;
grant execute on function public.is_circle_member(uuid) to authenticated;
grant execute on function public.is_circle_admin(uuid) to authenticated;
grant execute on function public.is_goal_shared_with_me(uuid) to authenticated;
grant execute on function public.can_view_goal(uuid) to authenticated;
grant execute on function public.circle_member_count(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------
-- Row level security. Enabled on EVERY table; anonymous clients get no access at all.
-- ---------------------------------------------------------------------------------------------

alter table public.profiles enable row level security;
alter table public.goals enable row level security;
alter table public.progress_entries enable row level security;
alter table public.circles enable row level security;
alter table public.circle_members enable row level security;
alter table public.circle_join_requests enable row level security;
alter table public.goal_circle_shares enable row level security;

-- Table privileges are the layer BELOW row level security: a policy can only filter rows for an
-- operation the role is allowed to attempt in the first place, and some operations (TRUNCATE,
-- REFERENCES, TRIGGER) are not subject to policies at all. Supabase's default privileges grant ALL
-- on new tables in `public` to the API roles, so every table first drops those defaults and then
-- receives exactly the operations its policies below are written for. `authenticated` never holds
-- TRUNCATE, REFERENCES or TRIGGER on any table; `anon` and `public` hold nothing.

revoke all on table public.profiles from public, anon, authenticated;
revoke all on table public.goals from public, anon, authenticated;
revoke all on table public.progress_entries from public, anon, authenticated;
revoke all on table public.circles from public, anon, authenticated;
revoke all on table public.circle_members from public, anon, authenticated;
revoke all on table public.circle_join_requests from public, anon, authenticated;
revoke all on table public.goal_circle_shares from public, anon, authenticated;

grant select, insert, update, delete on table public.profiles to authenticated;
grant select, insert, update, delete on table public.goals to authenticated;
grant select, insert, update, delete on table public.progress_entries to authenticated;
grant select, insert, update, delete on table public.circles to authenticated;
grant select, insert, update, delete on table public.circle_members to authenticated;
grant select, insert, update, delete on table public.circle_join_requests to authenticated;
-- Shares are only ever added or removed (no update policy), so no UPDATE privilege either.
grant select, insert, delete on table public.goal_circle_shares to authenticated;

-- profiles ------------------------------------------------------------------------------------
-- The base table is owner-only in every direction. Everyone else reads `public_profiles`, which
-- exposes only the documented public surface.

create policy "profiles: owners read own row"
  on public.profiles for select
  to authenticated
  using (id = (select auth.uid()));

create policy "profiles: owners insert own row"
  on public.profiles for insert
  to authenticated
  with check (id = (select auth.uid()));

create policy "profiles: owners update own row"
  on public.profiles for update
  to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

create policy "profiles: owners delete own row"
  on public.profiles for delete
  to authenticated
  using (id = (select auth.uid()));

-- goals ---------------------------------------------------------------------------------------

create policy "goals: owner, shared circle members, or public"
  on public.goals for select
  to authenticated
  using (
    owner_id = (select auth.uid())
    or visibility = 'public'
    or (visibility = 'circles' and public.is_goal_shared_with_me(id))
  );

create policy "goals: owners insert own goals"
  on public.goals for insert
  to authenticated
  with check (owner_id = (select auth.uid()));

create policy "goals: owners update own goals"
  on public.goals for update
  to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

create policy "goals: owners delete own goals"
  on public.goals for delete
  to authenticated
  using (owner_id = (select auth.uid()));

-- progress_entries ----------------------------------------------------------------------------
-- Entries inherit the readability of their goal. Only the goal owner may write them, and only
-- against a goal they own.

create policy "progress_entries: readable when the goal is readable"
  on public.progress_entries for select
  to authenticated
  using (
    owner_id = (select auth.uid())
    or public.can_view_goal(goal_id)
  );

create policy "progress_entries: owners record on own goals"
  on public.progress_entries for insert
  to authenticated
  with check (
    owner_id = (select auth.uid())
    and exists (
      select 1 from public.goals g
      where g.id = progress_entries.goal_id and g.owner_id = (select auth.uid())
    )
  );

create policy "progress_entries: owners update own entries"
  on public.progress_entries for update
  to authenticated
  using (owner_id = (select auth.uid()))
  with check (
    owner_id = (select auth.uid())
    and exists (
      select 1 from public.goals g
      where g.id = progress_entries.goal_id and g.owner_id = (select auth.uid())
    )
  );

create policy "progress_entries: owners delete own entries"
  on public.progress_entries for delete
  to authenticated
  using (owner_id = (select auth.uid()));

-- circles -------------------------------------------------------------------------------------
-- Members (and the owner) can read their circles. Public and request_only circles are
-- discoverable by every signed-in user. Private circles are invisible to non-members.

create policy "circles: members read; discoverable circles readable by all"
  on public.circles for select
  to authenticated
  using (
    owner_id = (select auth.uid())
    or visibility in ('public', 'request_only')
    or public.is_circle_member(id)
  );

create policy "circles: owners create"
  on public.circles for insert
  to authenticated
  with check (owner_id = (select auth.uid()));

create policy "circles: owners update"
  on public.circles for update
  to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

create policy "circles: owners delete"
  on public.circles for delete
  to authenticated
  using (owner_id = (select auth.uid()));

-- circle_members ------------------------------------------------------------------------------
-- Membership is visible to fellow members. Admission is exactly the task's rule: a row may be
-- inserted only by
--   * the circle owner (never as `owner`; that row comes from the trigger), or
--   * the user themselves, as `member`, while they hold an approved join request for the circle.
-- Admins do not admit members and there is no self-service join for public circles in Phase 01.
-- The approval is consumed by `circle_members_consume_join_request` the moment the row exists.

create policy "circle_members: members read membership of own circles"
  on public.circle_members for select
  to authenticated
  using (
    user_id = (select auth.uid())
    or public.is_circle_member(circle_id)
  );

create policy "circle_members: owner admits, or self-join with approved request"
  on public.circle_members for insert
  to authenticated
  with check (
    role <> 'owner'
    and (
      public.is_circle_owner(circle_id)
      or (
        user_id = (select auth.uid())
        and role = 'member'
        and exists (
          select 1 from public.circle_join_requests r
          where r.circle_id = circle_members.circle_id
            and r.user_id = (select auth.uid())
            and r.status = 'approved'
        )
      )
    )
  );

-- Only the owner changes roles, never the owner row itself, and never into `owner`.
-- `circle_members_guard_identity` keeps circle_id / user_id fixed, so an update can only be a role change.
create policy "circle_members: owner manages non-owner roles"
  on public.circle_members for update
  to authenticated
  using (role <> 'owner' and public.is_circle_owner(circle_id))
  with check (role <> 'owner' and public.is_circle_owner(circle_id));

create policy "circle_members: members leave; owner and admins remove members"
  on public.circle_members for delete
  to authenticated
  using (
    role <> 'owner'
    and (user_id = (select auth.uid()) or public.is_circle_admin(circle_id))
  );

-- circle_join_requests ------------------------------------------------------------------------
-- Users ask to join request_only circles. The owner or an admin decides; a decision is the only
-- update allowed and is stamped by `circle_join_requests_guard_update`.

create policy "circle_join_requests: requesters and admins can read"
  on public.circle_join_requests for select
  to authenticated
  using (
    user_id = (select auth.uid())
    or public.is_circle_admin(circle_id)
  );

create policy "circle_join_requests: users request request_only circles"
  on public.circle_join_requests for insert
  to authenticated
  with check (
    user_id = (select auth.uid())
    and status = 'pending'
    and decided_by is null
    and decided_at is null
    and not public.is_circle_member(circle_id)
    and exists (
      select 1 from public.circles c
      where c.id = circle_join_requests.circle_id and c.visibility = 'request_only'
    )
  );

create policy "circle_join_requests: admins decide"
  on public.circle_join_requests for update
  to authenticated
  using (public.is_circle_admin(circle_id))
  with check (
    public.is_circle_admin(circle_id)
    and status in ('approved', 'declined')
  );

create policy "circle_join_requests: requesters withdraw; admins clean up"
  on public.circle_join_requests for delete
  to authenticated
  using (
    user_id = (select auth.uid())
    or public.is_circle_admin(circle_id)
  );

-- goal_circle_shares --------------------------------------------------------------------------
-- The goal owner decides which of their circles may see a goal. Members of the target circle can
-- see that the share exists. There is intentionally no update policy: shares are added/removed.

create policy "goal_circle_shares: goal owners and circle members read"
  on public.goal_circle_shares for select
  to authenticated
  using (
    exists (
      select 1 from public.goals g
      where g.id = goal_circle_shares.goal_id and g.owner_id = (select auth.uid())
    )
    -- Members only see shares of goals that are actually shared right now (visibility = circles).
    or (public.is_circle_member(circle_id) and public.is_goal_shared_with_me(goal_id))
  );

create policy "goal_circle_shares: goal owners share into own circles"
  on public.goal_circle_shares for insert
  to authenticated
  with check (
    exists (
      select 1 from public.goals g
      where g.id = goal_circle_shares.goal_id and g.owner_id = (select auth.uid())
    )
    and public.is_circle_member(circle_id)
  );

create policy "goal_circle_shares: goal owners unshare; admins remove"
  on public.goal_circle_shares for delete
  to authenticated
  using (
    exists (
      select 1 from public.goals g
      where g.id = goal_circle_shares.goal_id and g.owner_id = (select auth.uid())
    )
    or public.is_circle_admin(circle_id)
  );
