# Supabase

Backend for InIt: PostgreSQL schema, row-level security (RLS) policies and, later, Edge Functions.
Nothing in this directory is deployed automatically. Applying a migration to a hosted project is a
deploy and needs explicit approval (see `docs/SECURITY.md`).

Rules (see `docs/SECURITY.md`, ADR 0006):

- Every table gets RLS. Policies are written per role and granted to `authenticated` only; the
  anon role has no table privileges at all.
- Table privileges are explicit. Supabase's default `GRANT ALL` on new relations is revoked from
  `public`, `anon` and `authenticated` on every table and view, and `authenticated` is granted
  exactly the row operations its policies cover (never `TRUNCATE`, `REFERENCES` or `TRIGGER`).
  Views that read with their owner's privileges (`public_profiles`) are `SELECT`-only, because a
  write through such a view would skip the base table's policies.
- The service-role key is used only by server-side tooling and never by the app or by any
  committed file in this repository.
- Local secrets belong in `supabase/.env` (gitignored). The local anon key printed by
  `supabase start` goes into `Config/Secrets.Development.xcconfig` (gitignored) if you want the app to talk
  to the local stack.

## Layout

| Path | Purpose |
| --- | --- |
| `migrations/0001_initial_schema.sql` | Phase 01 schema: `profiles` (+ `public_profiles` view), `goals`, `progress_entries`, `circles`, `circle_members`, `circle_join_requests`, `goal_circle_shares`, helper predicates, triggers and all RLS policies. |
| `migrations/0002_product_expansion.sql` | Additive: the `attendance_detected` evidence class and `goals.tracking_source`. |
| `migrations/0003_pea_pod_redesign.sql` | Additive: a person's Milo and its visibility on `profiles`, a circle's pod look, the `user_blocks` table, and `circle_pod()`. **Written against the contract tests only; not yet applied to any database, local or hosted.** Run `supabase db reset` on a local stack before it goes anywhere else. |
| `migrations/0009_goal_periods.sql` | Additive: the `monthly` cadence, `goals.schedule` (days, end date, reminders, time zone), and `goal_period_completions`, one insert-only row per goal and period whose target was reached; its primary key `(goal_id, period_key)` is the duplicate guard. **Not applied to any hosted database.** |
| `migrations/0007_friendships.sql`, `0008_friend_presence.sql` | Friendships through `change_friendship()`; presence sharing, off by default. |
| `migrations/0010_presence_devices.sql` | Presence per device, fading to away then offline by server time. |
| `migrations/0011_focus_rooms.sql` | Shared focus rooms: server-stamped, idempotent events; join rules for friends, circles and invites. |
| `migrations/0012_group_challenges.sql` | Challenges with friends: consent to join, one contribution per entry, no sensitive ranking. |
| `migrations/0016_group_commitments.sql` | Group commitments (together, side by side, competitive) on the 0012 tables plus `commitment_contributions`, rest days, `tracking_source_classes`; circle activity events, reactions, encouragement, notification preferences, read marks. Ranking refused server-side for non-comparable metrics. **Not applied to any hosted database.** |
| `migrations/0013_contact_discovery.sql` | Opt-in discovery by verified email or phone; transient, rate-limited matching that stores nothing. |
| `migrations/0017_achievements.sql`, `0018_rewards.sql` | Achievement catalog, unlocks and Milo's reward inventory (`claim_reward`). |
| `migrations/0019_authorization_hardening.sql` | Fixes from the authorization review: random hidden-name aliases, no direct reads of `challenge_members`, verified circle-wide feed events, achievement windows, rank-aware member removal, caps under concurrency. `tests/authorization_hardening.sql` reproduces each finding. |
| `migrations/0020_achievement_visibility.sql` | Privacy review batch 2: `set_achievement_visibility` (narrow or widen a held unlock whatever its window), `tracking_source_classes` for rings, insights and per-kind workouts, a body-wording refusal of ranking in `create_group_commitment`, achievement feed events only for a held, shared, non-health unlock. `tests/privacy_review_batch2.sql` reproduces each. **Not applied to any hosted database.** |
| `migrations/0021_group_commitment_invitations.sql` | Members start together and side-by-side commitments (ranking still needs an owner or admin), creating in a circle invites every other circle member who is not blocked, `list_my_commitment_invitations`, a five-a-day cap. `tests/group_commitment_invitations.sql` covers roles, blocks, decline and re-invite, leaving, removal and cross-circle leakage. **Not applied to any hosted database.** |
| `migrations/0023_circle_achievements.sql` | Circle achievements (ADR 0023): `circle_achievements` (unique per circle, counts-only evidence), progress, `circle_cosmetics` (decorations granted to the circle once), `evaluate_circle_achievements` (member only, rate limited, idempotent) and a throttled evaluation after `record_commitment_contribution`, `apply_circle_decoration`, a guard on `pod_decoration_id`. `tests/circle_achievements.sql` pins each rule at its boundary. **Not applied to any hosted database.** |

`Packages/InItKit/Tests/InItCoreTests/SupabaseSchemaContractTests.swift` reads the migration and
asserts that every table enables RLS and has policies, that table grants are explicit and match
those policies (and that `public_profiles` is read-only), that CHECK constraints mirror the
`InItCore` enums, that the public profile surface and circle admission rule hold, and that no
privileged credential name appears. Run it with `make package-test`.

## Schema overview

- **profiles** — one row per `auth.users` row, created automatically by a trigger on sign-up
  (names from sign-up metadata are trimmed and truncated so bad input can never fail the sign-up).
  The table is owner-only: only the owner can read or write their row, including `theme_id` and
  `joined_at`.
- **public_profiles** — view over `profiles` exposing exactly `id`, `handle`, `display_name`, `bio`,
  `avatar_url`, `banner_url`, the surface `docs/SECURITY.md` permits. Readable by any signed-in
  user. The view is owned by the migration role and so bypasses the base table's RLS on purpose;
  its column list is the privacy boundary and is pinned by the contract test. Clients read other
  users' profiles from this view and their own from `profiles`.
- **goals** — owned by a user. `visibility` is `private` (default), `circles` or `public`.
  Enum columns (`category`, `metric_kind`, `cadence`, `visibility`, `tracking`) are `text` with
  CHECK constraints using the snake_case form of the Swift raw values (`habit_reduction`,
  `automatic_when_authorized`).
- **progress_entries** — owned by the goal owner; readable by whoever can read the goal.
  `evidence` is transparency metadata (`device_corroborated`, `inferred`, `self_reported`,
  `unconfirmed`) and never affects how much an entry counts.
- **circles** — `private` (default), `public` or `request_only`. Members read their circles;
  public and request-only circles are discoverable by every signed-in user.
- **circle_members** — roles `owner`, `admin`, `member`. The owner row is inserted by a trigger
  when a circle is created. Admission follows one rule: a row is inserted either by the circle
  owner, or by the user themselves (as `member`) while they hold an approved
  `circle_join_requests` row. Only the owner changes roles; `circle_id`/`user_id` are immutable
  (trigger). Members can leave; the owner and admins can remove members. Admins do not admit
  members, and there is no self-service join for `public` circles yet: how public circles admit
  members without an owner decision is a Phase 02 (`02-01`) decision.
- **circle_join_requests** — `pending` → `approved` / `declined`, decided by the owner or admins
  (`decided_at` is stamped by a trigger). An approval is single-use: the request row is deleted
  when the membership row is created, and every request for the pair is deleted when the
  membership ends. A removed member therefore needs a fresh approval to rejoin.
- **goal_circle_shares** — which circles a `circles`-visibility goal is shared with. Only the goal
  owner can add shares, and only into circles they belong to.

- **profiles.milo_appearance / shows_milo_to_others** (0003) — the person's own Milo as bounded
  JSON, and whether others may see it. Owner-only like the rest of the row and deliberately absent
  from `public_profiles`.
- **circles.pod_style_id / pod_decoration_id** (0003) — the pod's own look; short lowercase ids,
  null to follow the circle's theme.
- **user_blocks** (0003) — one row per block. Only the blocker can read, create or delete it;
  there is no update. The blocked person cannot see it.
- **circle_pod(circle, max_seats)** (0003) — the one way another person's Milo is read. Returns
  rows only to a member of that circle, skips anyone blocked in either direction, returns no look
  for a member who hides theirs, and never more than 24 rows. `is_blocked_with` backs it and is
  not callable by any API role, because asking it directly would reveal a block.

Helper functions (`is_circle_owner`, `is_circle_member`, `is_circle_admin`,
`is_goal_shared_with_me`, `can_view_goal`, `circle_member_count`) are `security definer` so
policies can consult membership without recursing. They only answer questions about the calling
user.

## Migration order hazard: 0015 is reserved

Number `0015` is reserved by another worktree (circle identity) and is not in this branch, so the sequence
here goes `0014`, `0016`, `0017`, `0018`, `0019`. If `0015` lands after later migrations have already been
applied to a database, a plain `supabase db push` refuses because it sits before the latest applied version;
use `supabase db push --include-all` to apply it out of order. Check that `0015` does not touch the objects
`0016`+ replace (`circle_members`, circle helpers) before doing so, and never renumber an applied migration.

## Running the SQL tests without the Supabase CLI

Each file in `supabase/tests` is a self-contained script that rolls back. Against a throwaway Postgres
(for example the `ghcr.io/supabase/postgres` image on an unused port, never a hosted database), apply
`migrations/*.sql` in order with `psql -v ON_ERROR_STOP=1`, then run each test file the same way; a passing
file prints `<name>: all checks passed`. A plain image's `auth.users` lacks `phone`, `email_confirmed_at`
and `phone_confirmed_at`, which `0013` reads: add them first with `alter table` as the `supabase_admin` role.

## Applying the migration locally

Prerequisites: Docker Desktop (or another Docker runtime) and the Supabase CLI.

```bash
brew install supabase/tap/supabase
```

From the repository root:

```bash
# 1. One-time: create supabase/config.toml for the local stack. Existing migrations are kept.
supabase init

# 2. Start the local Postgres, Auth, PostgREST and Studio containers.
supabase start

# 3. Apply every file in supabase/migrations to the local database (drops and recreates it).
supabase db reset

# Alternatively, apply only migrations that have not run yet:
supabase migration up
```

`supabase start` prints a local API URL and a local anon key. They only work against the
containers on your machine. If you want the app to use them, put them in the gitignored
`Config/Secrets.Development.xcconfig` (copy `Config/Secrets.example.xcconfig`). Never commit them.

Useful checks after applying:

```bash
# Open Studio at the URL printed by `supabase start`, or query directly:
supabase db diff            # should be empty: schema matches the migrations
supabase stop               # tear the local stack down
```

Policies can be exercised in the SQL editor by impersonating a user:

```sql
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"<a user uuid>","role":"authenticated"}', true);
select * from public.goals;   -- only rows that user may see
reset role;
```

## Applying to a hosted project

Not done from this repository without explicit approval. When approved, the flow is
`supabase link --project-ref <ref>` followed by `supabase db push`; both require the project's
database password, which lives only in the local `supabase/.env` or the CLI keychain.
