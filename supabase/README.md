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
| `migrations/0015_circle_identity.sql` | Circle picture and identity, `circle-avatars` bucket and storage policies. Landed after `0016`+ (see below). |
| `migrations/0023_circle_achievements.sql` | Circle achievements (ADR 0023): `circle_achievements` (unique per circle, counts-only evidence), progress, `circle_cosmetics` (decorations granted to the circle once), `evaluate_circle_achievements` (member only, rate limited, idempotent) and a throttled evaluation after `record_commitment_contribution`, `apply_circle_decoration`, a guard on `pod_decoration_id`. `tests/circle_achievements.sql` pins each rule at its boundary. **Not applied to any hosted database.** |
| `migrations/0024_profile_cosmetics.sql` | Equipped profile frame and banner (`set_profile_cosmetics`), visible only to friends, circle and commitment mates, never across a block; equipping needs inventory (0018). Growth-sourced frames cannot be owned through any client path yet (ADR 0020). **Not applied to any hosted database.** |
| `migrations/0025_account_deletion.sql` | `delete_my_account()` and a `BEFORE DELETE` hand-over trigger on `auth.users`: circle ownership and commitment creators pass on, circle-wide events lose their actor, sessions end. `circles.owner_id` and `group_challenges.creator_id` are now `RESTRICT` (a safety net after the hand-over). **Not applied to any hosted database.** |
| `migrations/0028_review_fixes.sql` | Review fixes (docs/PHASE6_COORDINATION.md): `challenge_finished_with_others` needs two contributors with three distinct days after a 24 h lead (no more same-sitting `pod-power` / `challenge-finisher` and so no frame/banner for two fresh accounts); the 0023 ceiling guard is gone and a day is clamped to the ceiling instead of refused; `can_see_cosmetics` counts current challenge members only; `claim_circle_member_reward` throttle (`circle_reward_claim_runs`) and pruning of old `circle_evaluation_runs` by the contribution hook; `list_group_challenges` lists legacy challenges only and `respond_to_challenge(true)` refuses a commitment; weekly Together commitments can complete 'First one together'; `evaluate_circle_achievements` -1 is the documented 'throttled' answer. `tests/review_fixes.sql` reproduces each finding (fails on a chain without it). **Not applied to any hosted database.** |
| `migrations/0029_shared_circles.sql` | Shared circles (ADR 0029): server-made invite codes (`circle_invites`, members of code-accepting circles only), `redeem_circle_invite` (uniform failure, rate limited), member limits and block checks on every membership insert, `join_public_circle`, request / approve / decline, leave, remove, `transfer_circle_ownership`, `regenerate_circle_invite`, `circle_members_public`, `my_circles` / `discoverable_circles` / `circle_detail` (typed cards, never a code), `adopt_local_circle`. `tests/shared_circles.sql` covers each rule; `scripts/circles-api-check.sh` runs the lifecycle with real sessions. **Not applied to any hosted database.** |
| `migrations/0031_ai_foundation.sql` | InIt AI (ADR 0033, docs/ai): `ai_settings` (consent; `health_context` locked false), `ai_memories` (owner-only, approved/proposed), `ai_usage_daily` / `ai_usage_events` (read-only to the owner, no text), `ai_response_cache`, private schema `init_ai` (global spend, gateway key hash, usage view), `ai_reserve` / `ai_settle` (gateway-only, bound to `auth.uid()`). All cascade on account deletion. `tests/ai_foundation.sql` covers each rule. **Not applied to any hosted database.** |
| `functions/ai-gateway` | The InIt AI Edge Function; logic in `functions/_shared/ai` (tested with `node --test supabase/functions/_shared/ai/tests/`). **Not deployed.** |
| `migrations/0032_notifications.sql` | Notifications (docs/NOTIFICATIONS_BACKEND.md): `push_devices` (RPC-only writes, a token moves between accounts), `notification_preferences` (own row), `notifications` history + push outbox filled only by triggers through `init_enqueue_notification` (blocks, categories, dedupe, 10-minute cooldown, daily cap, quiet hours), read marks, and the server-only sending side (`claim_pending_notifications`, `finish_notification_push`, `remove_push_device`, `prune_notifications`) used by `functions/send-push`. `tests/notifications.sql`. **Not applied to any hosted database.** |
| `migrations/0033_blocked_people_names.sql` | `my_blocked_people()` (ADR 0036): the caller's own blocks with the blocked person's handle and display name as snapshotted on `user_blocks` at block time (trigger), never who blocked the caller; `authenticated` only. Numbered 0033 because 0031/0032 are taken on other branches. `tests/blocked_people_names.sql` covers it. **Not applied to any hosted database.** |
| `migrations/0034_profile_media.sql` | Profile pictures others can see (ADR 0036): private `profile-media` bucket (JPEG, 8 MB), objects `<owner>/(avatar\|banner)-<random>.jpg`, owner-only insert/delete, no UPDATE policy, others read only current pictures and never across a block; `avatar_url` / `banner_url` hold own-folder object paths (CHECK), written only by `set_own_profile_picture(kind, object_path)` (column grants revoked); other stored values cleared; deleted accounts' folders queued for cleanup. `tests/profile_media.sql` covers it. The app uses it only with `SUPABASE_PROFILE_MEDIA = YES`. **Not applied to any hosted database.** |
| `migrations/0035_friend_profile_details.sql` | A friend's profile (ADR 0041): `friend_profile_details(friend)` returns shared circles, running challenges both are active in (not where the friend hides their name), mutual friends (never across a block with either person), friends-visible non-health achievements and goals shared with a circle both are in (never a private, archived or Health-fed goal; Health entries never counted; a recorded period completion shows as done). Null for anyone not an accepted friend and across a block. `list_friend_connections` returns pictures only as own-folder paths, and the banner and Milo (only when `shows_milo_to_others`) only for accepted friends. `public_profiles.banner_url` and the storage read of `banner-*` objects are limited to the owner and accepted friends. A block now ends any friendship between the two. `tests/friend_profile_details.sql` checks each rule (run on a throwaway local Postgres). **Not applied to any database.** |
| `tests/integration_chain.sql` | Cross-stream proof for `0015`-`0025` on one chain: deletion of a rich user (invitations, circle achievements, cosmetics, evaluation runs), evaluation with blocked and deleted members, the `0021` cap and `0019` rules after `0025`, SECURITY DEFINER and RLS catalog checks. |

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

## Migration numbers: 0015 landed late, 0022 is absent

`0015` (circle identity) was written on another branch and merged after `0016`+ existed, so a database that already
holds `0016`+ and has never seen `0015` needs `supabase db push --include-all`. Verified on a real local stack
(2026-12-02, Supabase CLI 3.4.0): with `0001`-`0014` and `0016`-`0025` applied and `0015` added afterwards,
`supabase migration up` and a plain `supabase db push` both refuse (`MigrationMissingRemoteError` /
`DbPushMissingRemoteError`: "Found local migration files to be inserted before the last migration on remote database",
suggesting `--include-all`); `supabase db push --include-all` then applies exactly `0015_circle_identity.sql`, and the
resulting schema (`pg_dump --schema-only` of `public`, `init_authorization`, `init_account_deletion`, plus the storage
policy names) is byte-identical to a fresh `supabase db reset` apart from the dump's random `\restrict` token, and all SQL
tests pass on it. `0015` does not touch anything `0016`+ replaces, so the order does not matter. Never renumber an applied
migration.

`0022` is intentionally absent. ADR 0022 (group commitment creation and the tracking link) shipped as `0021`; the number
`0022` was reserved by another stream for a migration that was never needed (`docs/INTEGRATION_MATRIX.md`: "0022 if
needed"). The CLI orders by version string and does not require a contiguous sequence (the verified fresh chain applies
`0021` then `0023`), so the gap is harmless. Do not backfill it: a migration numbered `0022` added later would sort
before `0023`+ and need `--include-all` on any database that already has them.

## Verified apply procedure (real local Supabase CLI stack)

Verified 2026-12-02 on Supabase CLI 3.4.0 (images: postgres 17.12.0.002, gotrue v2.198.0, kong 2.8.1, postgrest v16.6,
realtime v2.177.1, storage-api v1.98.8). Use a project directory outside this repo (the repo's `supabase/` has no
`config.toml`; CLI 3.x calls it `config.jsonc`) and copy the migrations in:

```bash
P=/some/scratch/dir/stack && mkdir -p "$P" && cd "$P" && supabase init
# Edit supabase/config.jsonc: unique "project_id"; change EVERY port (api, db, shadow_port, studio, local_smtp, analytics,
# edge_runtime.inspector_port, db.pooler) away from the defaults and from any other stack on the machine; set
# studio/local_smtp/analytics/edge_runtime "enabled": false. Keep auth, storage, realtime, rest (api) and kong.
cp /path/to/repo/supabase/migrations/*.sql supabase/migrations/
supabase start -x studio,imgproxy,edge-runtime,logflare,vector,mailpit,postgres-meta
```

The stack used for verification: project_id `w6verify`, API/Kong `57101`, db `57102`, shadow `57100`; running: db, auth
(GoTrue), storage-api, realtime, rest (PostgREST), kong; off: studio, imgproxy, edge runtime, analytics/logflare, vector,
mailpit, postgres-meta, pooler. `supabase start` applies the whole chain; `supabase db reset` re-applies it from empty.

Fresh chain: `supabase db reset` applied `0001`-`0025` (24 files) in order with no error; `supabase db lint --schema public`
reports no schema errors.

Upgrade of an existing database (verified): `supabase db reset --version 0014`, create users through real GoTrue and data through
the real RPCs and API (profiles, a friendship, a request-only circle with two approved members, goals, a legacy group challenge
with an accepted and a declined invitation and two contributions, a direct message, a block), then `supabase migration up`
applied `0015`-`0025` without a reset. Row counts and checksums of every table were identical before and after, the legacy
challenge still works through `record_challenge_contribution` and `group_challenge_standings`, and the new functions work on
the old data (a commitment in the old circle invites the old members, blocked people are skipped, `evaluate_circle_achievements`,
`circle_achievement_overview`, `delete_my_account` handing the circle to the remaining member and removing the commitments nobody
else was in). Legacy challenges (`start_day` null) are not commitments: `list_group_commitments` does not return them by design.

Tests on a stack that keeps real GoTrue and storage schemas (does not drop `public`, every file rolls back):

```bash
scripts/db-test-stack.sh supabase_db_<project_id>          # every supabase/tests/*.sql, PASS/FAIL per file
scripts/two-account-api-check.sh <project dir> [--markdown out.md]   # real sessions through Kong, see docs/TWO_ACCOUNT_VERIFICATION.md
```

`scripts/db-test.sh` is for a bare Postgres container (it drops `public` and adds the `auth.users` columns GoTrue would add).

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
