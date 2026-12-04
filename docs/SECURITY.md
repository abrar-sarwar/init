# Security and privacy requirements

## Credentials

- **Never commit credentials.** `Config/Secrets*.xcconfig`, `.env*` and common key files are
  gitignored. `Config/Secrets.example.xcconfig` is the only template and contains placeholders.
- **Only the Supabase anon/publishable key may ship in the app.** It is a project identifier, not
  a secret; authorization is enforced by row-level security. The service-role key must never exist
  in this repository, in CI variables exposed to the app build, or in the app.
- `ConfigurationLoader` refuses to start if the configured key has privileged shape
  (`sb_secret_` prefix or a legacy JWT whose `role` is not `anon`). SwiftLint has a custom rule
  that fails on `sb_secret_` / `service_role` string literals.
- Server-side secrets (AI provider keys, sponsor integrations, APNs keys) live only in Supabase
  Edge Function secrets or equivalent server configuration.

## Authorization

- All private user data is protected server-side: PostgreSQL row-level security on every table,
  with policies written per role. The client never decides what it may read.
- Edge Functions perform any privileged operation and validate the caller's JWT.
- The app treats `RepositoryError.unauthorized` as a normal, expected state.

## Data defaults

- Goals default to `private`. Sensitive categories (finance, habit reduction, wellness) are
  always private by default; the user may choose to share.
- Circles default to `private`.
- Profiles expose only handle, display name, bio and media the user uploaded.

## Pods, Milos and blocking

- A circle's pod shows its members' Milos to members only, whatever the circle's visibility.
  Someone outside sees a closed pod and the member count; no member data is loaded for them.
- A person's Milo is not part of their public profile. It reaches another person only through a
  circle they share, and never if its owner turned "Show my Milo to others" off (they are still
  counted as a member).
- A profile frame or banner reaches another person only if they are the owner's accepted friend or share a circle
  or group challenge with them, never across a block, never if no longer owned, and never one earned from a
  health-derived achievement the owner keeps private (ADR 0020).
- Blocking applies in both directions and everywhere another person is drawn or listed: pods,
  member lists, chat, clips, challenge participants and leaderboards. The blocked person is never
  told. A block can be undone by the person who made it.
- Pods, recaps and share cards are built from recorded membership and progress only. Nothing is
  padded, and a share card carries the sharer's own Milo and totals, never other members.
- See ADR 0010 and `supabase/migrations/0003_pea_pod_redesign.sql`.

## Shared commitments, achievements and rewards (migration 0019)

- Membership tables are not readable by clients; roster, standings and totals come only from
  `SECURITY DEFINER` functions that check the caller. A member who hides their name is shown under a random
  per-membership alias, never a value derived from public ids. Zone, personal target and pauses reach only the
  member and a commitment admin.
- A group total is withheld (only "target reached" is answered) while fewer than three people have contributed
  and someone's amount is withheld from the viewer, so a viewer cannot subtract their own number.
- Circle-wide feed events (`challenge_started`, `challenge_completed`, `milestone_reached`) are verified against
  server data and carry a server-built key and title; personal events are unique per publisher, capped per day,
  and deleted with the account.
- **Residual limits, stated plainly.**
  - The server cannot classify free text. A competitive commitment needs a metric source the server recognises
    as rankable (`tracking_source_classes`, or `healthkit.workouts.*`); title, categories and tags are
    client-supplied, so a custom client can still describe a rankable metric in an unflattering way. It cannot
    create a ranked commitment for an unknown, absent, personal-only or collective-only source.
  - Achievements whose inputs live on the device (`server_eligible = false`: streaks, counts of commitments,
    steps, focus time, Milo growth) are **self-reported by design** (ADR 0018). The server accepts the unlock
    and, within a seasonal or day-one window, only inside that window; it cannot verify the underlying data.
    `claim_reward` therefore grants cosmetics for those unlocks too: a custom client can obtain them. Cosmetics
    carry no money, ranking or privilege, and a server-eligible unlock is granted only when the server verified
    it. Server-eligible unlocks (circle membership, collective challenges) are checked against real rows, and a
    pod or finisher unlock needs at least two contributing people; two accounts owned by one person can still
    satisfy that.
  - Honest late sync: a window achievement is accepted up to seven days after its window closes if the claimed
    moment is inside the window; the stored moment is always clamped into the window.
  - Closed by migration 0025 (was L8): deleting a challenge's creator used to cascade to the shared challenge for
    everyone. The creator role is now handed over first; see "Account deletion" below.

## Health, motion and location

- Access is optional, requested per purpose, and only when a goal's `TrackingPreference` asks for it.
- Raw location histories are never stored server-side in shareable form and never shown to
  circles or sponsors. Only derived facts (e.g. "a visit matched your gym goal") are kept.
- HealthKit data is never used for advertising, sponsor targeting or sold in any form.
- Missing tracking evidence is displayed neutrally (`EvidenceClassification`) and never framed as
  dishonesty; every classification counts in full toward progress.

## AI (Milo)

- `MiloGuidanceProviding` returns suggestions only. No implementation may create, modify or
  archive goals, record progress, change visibility, or call privileged APIs.
- Prompts and model calls happen server-side (Edge Functions) with per-user authorization;
  provider keys never reach the device.
- Milo output is labelled as suggestions in the UI.
- InIt AI (ADR 0033, docs/ai/privacy-and-security.md): one gateway (`ai-gateway`) verifies the session, never trusts
  body user ids, uses the caller's JWT (no service-role key), enforces per-user and global limits, minimises context and
  validates output. Off by default (`AI_MODE`, `AI_ENABLED`, per-person consent). Health-derived context is never sent.
  The Gemini API terms (consumer use, 18+) must be resolved before production.

## Public content (future)

Reporting, blocking and moderation tooling ship before any public surface (public circles' content,
video) is enabled. Sponsored content is always disclosed.

## Development builds are not distribution builds
The `InIt-Development` scheme builds the development environment (DevelopmentFixtures seeded, Developer Tools). Its archive
action uses `Debug-Development` so an upload is refused by the store, and the app records the Xcode build action in
Info.plist (`InItBuildAction`): a development-environment build whose action is `install` (an archive) shows the configuration
failure screen and does not start. `scripts/deploy-iphone.sh` still installs Release-Development on the owner's own device
(`build`, not `archive`) on purpose. Not verified on a real archive in this review: that `$(ACTION)` expands to `install` in
Info.plist during `xcodebuild archive` should be confirmed once with the first real archive.

## Operational

- No cloud infrastructure is deployed, purchased or published without explicit approval.
- Logging uses `os.Logger`; personal data is marked `.private`.
- Dependencies are limited to Apple frameworks and `supabase-swift`.

## Account deletion (migration 0025)

Entry point: `public.delete_my_account()`, `SECURITY DEFINER`, `search_path = ''`, no parameters (it can only delete the
caller, identified by `auth.uid()`), refused when nobody is signed in (`28000`), revoked from `public` and `anon`,
granted to `authenticated`. It returns `true` when it deleted the account and `false` when the account was already gone,
so a retry after a lost response is a clean no-op. A `BEFORE DELETE` trigger on `auth.users`
(`init_account_deletion.prepare`) hands over what other people still need, so the same rules apply to a deletion from
the dashboard or the Auth admin API. Everything else is the existing `ON DELETE CASCADE` chain from `auth.users`, which
`supabase/tests/account_deletion.sql` proves by scanning every foreign key to `profiles` and `auth.users`, and every
`uuid` and `text` column in `public`, for the deleted id.

Rules for what other people keep:

- **Circles the user owns.** Ownership passes to the oldest admin, else the longest-standing member (tie: lowest id), and
  that member's role becomes `owner`. A circle with nobody else in it is deleted. Images of transferred circles stay.
- **Shared commitments the user created** (closes L8). While anyone else is still in it (joined or paused), it continues:
  the creator role passes to the circle owner or admin who is in it, else the longest-standing joined member, and
  pending invitations sent by the old creator now come from the new one. With nobody else in it (only invitees, or only
  people who left), it is deleted. The deleted person's name appears nowhere on it afterwards.
- **Circle-wide feed events** (`challenge_started`, `challenge_completed`, `milestone_reached`) stay for the circle with
  `actor_id` and `publisher_id` null. Personal events are deleted.
- **Direct messages.** A conversation has exactly two people, so the whole conversation is deleted for both of them:
  the messages the user sent and the messages the other person sent in that thread. Said plainly in the confirmation.
- **Shared totals.** The user's contributions are deleted, so a surviving commitment's total and standings drop by what
  they contributed. Kept anonymised contributions would need a nullable owner on every contribution table and would
  still be personal data; not done.
- **Foreign keys changed.** `circles.owner_id` and `group_challenges.creator_id` are now `ON DELETE RESTRICT` (were
  `CASCADE`). After the handover nothing references the user, so the rule never fires; if someone ever deletes a profile
  row by hand while it still owns or created something shared, the database refuses instead of erasing other people's
  history. `guard_circle_join_request_update` also now lets `decided_by` be cleared once the decider's account no longer
  exists: the 0001 guard restored it on every update, so `ON DELETE SET NULL` never worked and deleting anyone who had
  decided a join request would have failed.

### Data map

| Table or store | Outcome | Why |
|---|---|---|
| `auth.users`, `auth.identities`, `auth.sessions`, `auth.refresh_tokens` | deleted | the account and every sign-in on every device |
| `profiles` (handle, name, bio, avatar and banner URLs, theme, Milo look, interests, flags) | deleted | personal |
| `goals`, `progress_entries`, `goal_period_completions`, `goal_circle_shares` | deleted | personal |
| `circles` owned by the user | transferred to an admin or the longest-standing member; deleted if nobody else is in it | other people keep their circle |
| `circle_members` (own rows), `circle_join_requests` (own requests) | deleted | personal |
| `circle_join_requests.decided_by` on other people's requests | anonymised (null) | the decision and its time stay for the requester and admins |
| `user_blocks` (both directions), `friendships` (sent, received, pending) | deleted | a relationship with a deleted person has no meaning; the other person's list shrinks |
| `friend_presence`, `friend_presence_devices` | deleted | personal |
| `focus_rooms` hosted, with their invites, events, notes of other people | deleted | the room is the host's; others lose that room |
| `focus_room_invites`, `focus_room_events`, `focus_room_notes` in other people's rooms | deleted (own rows) | personal |
| `group_challenges` created by the user | transferred while others are in it; otherwise deleted with members, contributions, invitations | shared history survives for the others |
| `challenge_members`, `challenge_contributions`, `commitment_contributions`, `commitment_rest_days`, `challenge_invitations` received | deleted (own rows) | personal; shared totals drop by this amount |
| `challenge_invitations` sent for surviving commitments | re-attributed to the new creator | pending invitees can still join |
| `challenge_members.removed_by` | anonymised (null) | |
| `direct_conversations`, `direct_messages` | whole conversation deleted for both people | two-person data; no half conversation |
| `circle_activity_events`, personal kinds | deleted | personal |
| `circle_activity_events`, circle-wide kinds | kept, `actor_id` and `publisher_id` null | the circle's own history, no personal identifier |
| `circle_event_reactions` | deleted (own reactions; reactions on deleted events cascade) | personal |
| `circle_encouragements` | deleted, sent and received | a message to or from a person |
| `circle_notification_preferences`, `circle_read_state` | deleted | personal |
| `discovery_settings`, `contact_match_usage` | deleted | personal. Contact matching stores no hashes of the user's contacts at all (0013). |
| `user_achievements`, `achievement_progress`, `achievement_events` | deleted | personal |
| `cosmetic_inventory`, `reward_grants`, equipped cosmetics on the profile | deleted | personal |
| `achievement_definitions`, `reward_definitions`, `tracking_source_classes` | kept | catalogs, no personal data |
| `init_account_deletion.storage_cleanup_queue` | kept until cleaned | holds circle ids of deleted circles only, never a person; not readable by API roles |
| Storage bucket `circle-avatars` | transferred circles: stay. Deleted circles: folder queued for removal, **not removed by SQL** | see below |
| Reports, device push tokens | no such tables exist in this schema | nothing to delete; add to this map when they are built |
| Hosted-database backups and logs | outside SQL's reach | retained per the Supabase plan's backup window, then gone; say so in the privacy policy |

Storage: Supabase refuses direct deletes on `storage.objects` (the file would stay in the bucket regardless), so SQL
cannot remove an avatar file. The folder of every circle deleted with an account is queued in
`init_account_deletion.storage_cleanup_queue`; until a service-side job removes those prefixes through the Storage API
the files stay in the private bucket, unreachable by anyone (the read policy needs the circle row). That job does not
exist yet: see `docs/DEPLOYMENT.md`.

### Sessions

Deleting the `auth.users` row cascades to `auth.sessions` and `auth.refresh_tokens` in GoTrue, and the prepare step
deletes both explicitly too, so no refresh token survives. An access token already issued stays cryptographically valid
until it expires (one hour by default) but it names a user that no longer exists: it can read nothing, every insert
fails the foreign key to `auth.users`, and `delete_my_account` answers `false`. The client also signs out with the global
scope (best effort) and always clears its own stored session.

### The client

Order: typed confirmation (`DELETE` or the username) -> `delete_my_account` -> only on success, wipe everything this
device holds for that account (`LocalDataWipers`, reminders, tracking binding, onboarding draft, saved challenge ideas,
the SDK's Keychain session, Google's cached account) -> welcome screen. Offline or a server error wipes nothing, says so
plainly, and can be retried; a second tap while one is running does nothing. The confirmation lists what is deleted, what
other people will see, that it cannot be undone, and that Apple and Google accounts are deleted the same way.

What the device wipes (`LocalDataRegistry` lists every key; a test scans the sources and fails when a key written to the local
store or a personal UserDefaults key has no decision):

- **Sign out** removes only what must not survive to the next account on the device: Health, location and tracking data
  (tracking events and anchors, saved gyms and visits, body measurements, nutrition, group tracking links and the contribution
  outbox, goal Health entries).
- **Deleting the account** removes all of that and the account's goals, check-ins, achievements and rewards, Wrapped choices,
  Milo's look, profile frame and banner, onboarding draft, tutorial progress, focus timers of its goals, saved challenge ideas,
  circle achievement cache and celebration marks, media files, the local profile and the presence device id.
- The local **shared worlds** (circles, messages and their inbox preferences, blocks, challenges, sponsored challenges, the
  collective, focus rooms, group commitments, circle activity, circle achievements, videos, completions) cannot be split per
  account on this device, so deleting an account removes each of them as a whole, together with the in-memory copy a repository
  holds so it is not written back. Where a second account shares the device, those local worlds are reset for both; the server
  keeps the real copy when a backend is configured.

A deletion the server finished but whose answer was lost: the device writes a "deletion pending for <account>" mark BEFORE asking
the server. A deletion that comes back as "unauthorized" after the request was sent is treated as probably deleted (wipe, then
the welcome screen with a note). Offline keeps the mark; at the next launch with no session for that account the same wipe runs
and the mark is cleared. A refusal, or signing in or out again, clears the mark.

### Sign in with Apple (deploy blocker, not built)

Apple requires an app that offers Sign in with Apple to revoke the user's tokens when the account is deleted. Revocation
is a call to Apple's `/auth/revoke` with a client secret signed by the Apple private key and the user's Apple refresh
token. That needs a server secret (key, key id, team id, services id) and server storage of the Apple refresh token,
obtained by exchanging the authorization code at sign-in, which `signInWithIdToken` does not do. None of it belongs on
the device, so nothing is done client-side. Until an Edge Function exists the deleted account's Apple relationship stays
until the person removes InIt under Settings, their name, Sign in with Apple, which the confirmation tells them. This is a
release blocker for App Store review of a build that ships Sign in with Apple; see `docs/DEPLOYMENT.md`.

## Privacy review batch 2 (migration 0020)

Behaviour changes:

- A Milo piece earned from a health-derived achievement (trail shoes, sweatband, summit backdrop) is not part of the
  look published to the server or seen by others unless that achievement is shared. The owner still sees it.
- Narrowing an unlock to private reaches the server (`set_achievement_visibility`); an `achievement_unlocked` feed
  event needs a held, shared, non-health unlock.
- Group challenge contributions obey `SharingPolicy` and carry the day, not the minute. Circle leaderboards and
  shared goal lists leave Health-fed goals out. Wrapped sleep, meals and weight stats can never be shared. Circle
  Wrapped totals need five contributors who showed up.
- Tracking data (insight opt-ins, saved gyms, visits) is per account; signing out wipes Health and location data on
  the device and a successful account deletion wipes the account's local data (`LocalDataWiping`).
- HealthKit-sourced check-ins are in a file excluded from backups.
- Ranking is refused for weight, food and sleep-deprivation wording (client; `create_group_commitment` in SQL).

`App/InIt/PrivacyInfo.xcprivacy` declares: no tracking and no tracking domains; collected data types, all linked to
the account, never for tracking, purpose app functionality: email address (sign-in), name (display name and
handle), user id, other user content (bio, messages, challenge and commitment text), contacts (matching the people
you choose against people who opted in to be found), and fitness (derived progress such as step amounts for a shared
commitment you opted into, and an achievement badge you chose to share); required-reason API: UserDefaults, reason
CA92.1 (the app reads and writes its own defaults). Not declared, because the code does not do it: precise or coarse
location (gym visits stay on the device), health data (raw Health samples, sleep and body measurements never leave the
phone), advertising or analytics data. Unsure: whether Apple treats the derived step amounts and badge as Fitness or
Health, and whether a hashed contact value counts as Contacts (declared, the conservative choice); whether profile
photos and clips are uploaded in a production build (media is stored locally in this build, so photos are not
declared); third-party SDKs (Supabase, Google Sign-In) bring their own manifests. App Privacy labels in App Store
Connect must match this file and still need to be filled in by hand, with a privacy policy URL and in-app account
deletion against the server.

## Circle achievements (migration 0023)

A circle's achievements (ADR 0023) are decided by the server from the circle's own `commitment_contributions`, never from
what a client says. What makes them hard to forge, and what does not:

- **Elapsed days with at least two members, not proof of activity.** A member counts in a commitment only with kept days on
  three distinct days there; a commitment counts only with two such members (three across the circle for "Everyone in" and
  the thirty-day run). A creator who contributes alone, however many days, unlocks nothing. A day counts only after it is
  over in every time zone and only if it began at least 24 hours after the commitment was created. Blocked people (for
  whoever evaluates) and deleted accounts are ignored; paused and rest days are neutral, never a miss.
  **What a "kept day" is not:** the server does not verify the activity behind it. `record_commitment_contribution` accepts
  `day_completed = true` with `day_value = 0` from any joined member, and `circle_member_days` counts a completed day as
  kept (that is how a done-or-not tick works, and personal-only metrics cannot send anything else). The guard is therefore
  elapsed calendar time with several accounts in one circle, not real activity: about 8 days for "A steady week" (a creation
  lead of 24 hours, then seven steady days, two accounts), about 31 days for "A steady month" and "Everyone in"'s three
  members, and the kept-days ladder (25 / 100 / 500 / 1000) scales with accounts times days. Nothing these unlock is scarce
  or paid (see the frame and banner section below for the one thing others can see).
- **No ceiling guard (0028).** 0023 ignored a member whose value sat at ten times their target on three days. That treated
  an honest over-achiever (a 12 km run against a 1 km target) as a forger and discounted real progress, so it is gone, in
  SQL and in `CircleAchievementEvaluator`. The server now clamps a day to the ceiling (ten times the larger of the
  commitment's and the member's daily target, at most 10,000,000) instead of refusing it, so the stored and summed value
  stays bounded and nobody is ever dropped for a large day. A day with a number but no completion still needs the number
  to reach the target.
- **No client write path.** The tables are readable by circle members through RLS and writable by no API role. The only
  writer is a `security definer` function (`search_path = ''`) bound to `auth.uid()` being a member, rate limited to 30 an
  hour per person and circle, serialised per circle, idempotent. It is also run (throttled) after a contribution, inside a
  sub-transaction so a failure never undoes the contribution.
- **Once per circle.** `unique (circle_id, achievement_id)` and `unique (circle_id, reward_id)`: a circle's unlock and its
  decoration cannot be duplicated, and creating many circles does not farm anything because each needs its own real
  multi-member days. Only an owner or admin can apply a decoration, and a trigger refuses any write that puts an unowned
  decoration on a pod.
- **Nothing personal is stored.** Evidence is `{members, days, version}`; for "First one together" a commitment id. There is
  no user id, amount, health value or name in the circle tables (rate-limit bookkeeping aside, which cascades with the
  account), so deleting an account leaves the circle's achievements and its decorations as they were.
- **Residual collusion risk.** Two accounts belonging to one person that both keep days in a circle can unlock the low rungs
  (steady week, 25 days, first commitment); three can unlock the rest. The server cannot tell two accounts from two people,
  and does not try to (no device or network fingerprinting). The cost is calendar time (about 8 days with two accounts for a
  steady week, about 31 with three for a steady month), not effort, and the circle rewards are two pod decorations that are
  neither scarce nor sold. Anything scarcer or paid would need a different control (for example a verified-identity
  requirement) and must not be attached to these achievements.
- **First one together, weekly targets (0028).** A weekly Together commitment completes "First one together" when its end day
  is over everywhere and every full Monday-to-Sunday week that anyone was expected on reached the shared weekly target (a
  partial first or last week is never judged; a week all members rested or paused is neutral; at least one such week is
  needed). Nothing is stored and nothing is framed as a miss: a short week just means not completed yet. It adds no new
  forgery surface beyond the contribution rules above.
- **Evaluation throttles (0028).** `evaluate_circle_achievements` answers `-1` ("throttled", a normal answer and not an error)
  after 30 calls an hour per person and circle, and `null` when the caller is not a member. `claim_circle_member_reward`
  answers `throttled` after 10 heavy checks an hour per person and circle (cheap refusals answer first and use none of that
  budget). The contribution hook also prunes `circle_evaluation_runs` older than two days for the whole circle.

## Profile frames and banners other people see (migrations 0024, 0027, 0028)

Four frames and banners are visible to others because the server can check what backs them (ADR 0024). Visibility is limited to
friends, circle-mates and commitment mates, never across a block, and (0028) only to people who are **currently** in the
shared circle or challenge: a member who left or was removed no longer sees, or is seen by, the other.

| Item | Backed by | What the server checks | Honest cost to forge |
|---|---|---|---|
| `profileframe:finisher`, `profilebanner:podpower` | personal achievements `challenge-finisher`, `pod-power` | `challenge_finished_with_others` (0019, tightened in 0028): two distinct contributors, each with contributions on at least three distinct UTC days that began at least 24 hours after the challenge was created; for pod-power the collective target reached | Two accounts of one person, about three to four calendar days. Before 0028 it was minutes (no day or lead rule): finding R1-F1, fixed |
| `profilebanner:steadyweek`, `profileframe:steadymonth` | circle achievements `circle-steady-week`, `circle-steady-month` | `claim_circle_member_reward`: current member, the circle holds the unlock, three kept days in a commitment the circle rules count | Calendar time with two (week) or three (month) accounts: about 8 and about 31 days, not activity (a completed tick with value 0 counts as kept) |

**Product decision (accepted, not a hidden gap):** these are rare cosmetic frames and banners, not scarce, sold or ranking
items. We accept that a determined person with two or three accounts can wear them after the stated number of days, and do
not add identity or device fingerprinting for that. If any of them ever becomes scarce, paid or competitive, it needs a stronger
control first (verified identity, or server-verified activity from an attested source). What a frame or banner never reveals:
which achievement or circle it came from beyond its own art, and health-derived achievements are never shown to others.
Growth-sourced frames and banners remain "Only you see this one".
- **Blocks are caller-relative.** Whether someone's days count depends on who evaluates (a block is between two people), so
  the first evaluation that unlocks wins and, once unlocked, it is visible to every member. Nothing in the unlock row names the
  blocked person.

## Database verification findings (2026-12-02, real local stack)
The integrated chain `0001`-`0025` was run on a real Supabase CLI stack with real GoTrue sessions (details:
`docs/TWO_ACCOUNT_VERIFICATION.md`, `supabase/README.md`). Verified, not assumed:
- Every `SECURITY DEFINER` function in `public`, `init_authorization` and `init_account_deletion` (79 in `public` alone) has
  `search_path = ''`, and none is executable by `anon` or PUBLIC. The only `public` function `anon` can execute is the trigger
  function `guard_circle_admin_updates` (not definer, `search_path = ''`, a trigger function cannot be called directly). Every
  table in `public` has RLS enabled (no exceptions), and `anon` holds no privilege on any `public` table or view
  (`tests/integration_chain.sql`).
- The only foreign keys from a person's id to `RESTRICT` are `circles.owner_id` and `group_challenges.creator_id`, by design
  after the 0025 hand-over; every other reference cascades or is set null, and a generic scan of every foreign key and every
  uuid and text column in `public` finds no row naming a deleted user after `delete_my_account()` for a user with group
  invitations, circle achievements, cosmetics, an equipped frame and banner, and evaluation runs.
- Deleting an account ends the real GoTrue session: the old refresh token answers 400 `refresh_token_not_found`, the old access
  token 403 `user_not_found`. The access token remains a validly signed JWT until expiry and PostgREST still accepts it, but it
  can create nothing (foreign keys refuse circles, commitments and goals; `save_own_profile` answers false).
- 0019's hardening and 0021's five-a-day cap still hold after 0025; a server-eligible unlock cannot be forged with a self-made
  or backdated challenge; a solo contributor cannot unlock a circle achievement.
- Finding F1 (not a vulnerability): growth-sourced profile frames and banners can never be owned through a client path, so
  `set_profile_cosmetics` cannot succeed for a real user until ADR 0020's open decision is made. Any future server rule that
  grants them must follow ADR 0018 (the server grants only what it can check).
- Finding F2 (fixed): a test helper `public._t`, executable by PUBLIC, was left in the public schema by
  `tests/circle_identity.sql` on any database it ran on. Never run the SQL tests against a database that is not disposable.
- Residual, unchanged: a request-only circle's row (name, picture) is readable by every signed-in user (documented
  discoverability); circle-achievement evaluation is caller-relative with respect to blocks.


## Shared circles (migration 0029, ADR 0029)

- **Membership and role are decided by the database.** Every `circle_members` insert passes one trigger that enforces the member
  limit (circle row locked while counting) and refuses a block between the newcomer and the circle's owner or an admin; clients
  never write a role. Only `redeem_circle_invite`, `join_public_circle`, `resolve_circle_request`, an owner insert or an approved
  self-join can admit anyone.
- **Invite codes** are 10 characters from a 32-letter alphabet, made in the database, readable only by members of circles that accept
  codes, rotated by owners and admins, and never part of a circle card or a discovery listing. `redeem_circle_invite` has one failure
  (`null`) for every reason, records failures and refuses a person after eight in ten minutes, so it cannot be used to learn whether a
  code or a circle exists. A removed person can come back with a valid code: rotate it to stop that.
- **Discovery and details** show public and request-only circles to everyone except people blocked with the owner; private and
  invite-only circles do not exist for non-members. Member lists leave out anyone blocked with the viewer, both directions.
- **On the device**, the offline copy of a person's circles (including codes they may read) is one file per account, excluded from backups
  and removed with the account's other local data.
