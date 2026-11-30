-- Pea-pod redesign (feature/pea-pod-redesign). Additive only: no table, column, policy, grant or
-- view from 0001 or 0002 is weakened, altered or dropped.
--
-- 1. A person's Milo (InItCore.MiloAppearance) and whether it is shown to others
--    (InItCore.UserProfile.showsMiloToOthers) are stored on their own profile row.
-- 2. A circle can choose the look of its pod (InItCore.Circle.podStyleID / podDecorationID).
-- 3. Blocking (InItCore.BlockRepository) gets a table. A block is visible to the person who made
--    it and to nobody else.
-- 4. `circle_pod` is the one way another person's Milo is ever read: by a member of the same
--    circle, never across a block, never when the owner chose to hide it, and only a few at a time.
--
-- `public_profiles` is deliberately untouched. A Milo is not part of the public profile surface,
-- so being discoverable never exposes it; only people who share a circle see each other's.

-- ---------------------------------------------------------------------------------------------
-- 1. profiles — the person's own Milo.
-- ---------------------------------------------------------------------------------------------

alter table public.profiles
  add column if not exists milo_appearance jsonb
    constraint profiles_milo_appearance_shape check (
      milo_appearance is null
      or (jsonb_typeof(milo_appearance) = 'object' and octet_length(milo_appearance::text) <= 2048)
    );

alter table public.profiles
  add column if not exists shows_milo_to_others boolean not null default true;

comment on column public.profiles.milo_appearance is
  'InItCore.MiloAppearance as JSON (versioned; unknown ids fall back per slot in the app). Null means the default Milo. '
  'Owner-only like the rest of this table: other people only ever receive it through circle_pod().';
comment on column public.profiles.shows_milo_to_others is
  'When false, circle_pod() counts this person as a member but never returns their Milo.';

-- ---------------------------------------------------------------------------------------------
-- 2. circles — the pod's own look. It never restyles the members inside it.
-- ---------------------------------------------------------------------------------------------

alter table public.circles
  add column if not exists pod_style_id text
    constraint circles_pod_style_id_format check (pod_style_id is null or pod_style_id ~ '^[a-z0-9_]{1,32}$');

alter table public.circles
  add column if not exists pod_decoration_id text
    constraint circles_pod_decoration_id_format check (pod_decoration_id is null or pod_decoration_id ~ '^[a-z0-9_]{1,32}$');

comment on column public.circles.pod_style_id is
  'InItDesignSystem.PodStyle id chosen by the circle, or null to follow its theme. Unknown ids fall back in the app.';
comment on column public.circles.pod_decoration_id is
  'Seasonal pod decoration id, or null for none. Unknown ids draw nothing.';

-- ---------------------------------------------------------------------------------------------
-- 3. user_blocks — who has blocked whom.
-- ---------------------------------------------------------------------------------------------

create table public.user_blocks (
  blocker_id uuid not null references auth.users (id) on delete cascade,
  blocked_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint user_blocks_pkey primary key (blocker_id, blocked_id),
  constraint user_blocks_not_self check (blocker_id <> blocked_id)
);

comment on table public.user_blocks is
  'One row per block. Readable and writable only by the person who made the block; the blocked person is never told.';

create index user_blocks_blocked_id_idx on public.user_blocks (blocked_id);

alter table public.user_blocks enable row level security;

revoke all on table public.user_blocks from public, anon, authenticated;
-- A block is made or removed, never edited, so there is no UPDATE policy and no UPDATE privilege.
grant select, insert, delete on table public.user_blocks to authenticated;

create policy "user_blocks: blockers read own blocks"
  on public.user_blocks for select
  to authenticated
  using (blocker_id = (select auth.uid()));

create policy "user_blocks: users block as themselves"
  on public.user_blocks for insert
  to authenticated
  with check (blocker_id = (select auth.uid()));

create policy "user_blocks: blockers unblock"
  on public.user_blocks for delete
  to authenticated
  using (blocker_id = (select auth.uid()));

-- True when a block exists in either direction between the caller and `other_user_id`.
-- `security definer` because the caller cannot read rows in which they are the blocked party.
-- It is NOT callable by any API role: asked directly it would tell someone they had been blocked.
-- It exists only for circle_pod() below, which runs as the migration role.
create or replace function public.is_blocked_with(other_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.user_blocks b
    where (b.blocker_id = (select auth.uid()) and b.blocked_id = other_user_id)
       or (b.blocker_id = other_user_id and b.blocked_id = (select auth.uid()))
  );
$$;

revoke execute on function public.is_blocked_with(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- 4. circle_pod — the members of a circle as the caller is allowed to see them in its pod.
--
-- Rules, matching InItCore.PodRoster and InItFeatures.PodAssembler:
--   * Members only. Anyone outside the circle gets no rows, whatever the circle's visibility.
--   * No row for anyone blocked by, or blocking, the caller.
--   * `milo_appearance` is null and `shows_milo` false for a member who hides their Milo.
--   * The caller's own row comes first; the rest follow in joining order.
--   * At most 24 rows, however many are asked for. A large community is counted with
--     circle_member_count(), not loaded.
-- ---------------------------------------------------------------------------------------------

create or replace function public.circle_pod(target_circle_id uuid, max_seats integer default 24)
returns table (
  user_id uuid,
  display_name text,
  member_role text,
  joined_at timestamptz,
  shows_milo boolean,
  milo_appearance jsonb
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    m.user_id,
    p.display_name,
    m.role,
    m.created_at,
    (m.user_id = (select auth.uid()) or p.shows_milo_to_others),
    case
      when m.user_id = (select auth.uid()) or p.shows_milo_to_others then p.milo_appearance
      else null
    end
  from public.circle_members m
  join public.profiles p on p.id = m.user_id
  where m.circle_id = target_circle_id
    and public.is_circle_member(target_circle_id)
    and (m.user_id = (select auth.uid()) or not public.is_blocked_with(m.user_id))
  order by (m.user_id = (select auth.uid())) desc, m.created_at asc, m.user_id asc
  limit least(greatest(coalesce(max_seats, 24), 1), 24);
$$;

comment on function public.circle_pod(uuid, integer) is
  'Members of a circle for drawing its pod. Members only, block-aware in both directions, honours a hidden Milo, capped at 24 rows.';

revoke execute on function public.circle_pod(uuid, integer) from public, anon;
grant execute on function public.circle_pod(uuid, integer) to authenticated;
