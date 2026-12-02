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
  - Deferred: deleting a challenge's creator cascades to the shared challenge for everyone (L8).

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

## Public content (future)

Reporting, blocking and moderation tooling ship before any public surface (public circles' content,
video) is enabled. Sponsored content is always disclosed.

## Operational

- No cloud infrastructure is deployed, purchased or published without explicit approval.
- Logging uses `os.Logger`; personal data is marked `.private`.
- Dependencies are limited to Apple frameworks and `supabase-swift`.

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

A circle's achievements (ADR 0020) are decided by the server from the circle's own `commitment_contributions`, never from
what a client says. What makes them hard to forge, and what does not:

- **Real activity only.** A member counts in a commitment only with kept days on three distinct days there; a commitment
  counts only with two such members (three across the circle for "Everyone in" and the thirty-day run). A creator who
  contributes alone, however many days, unlocks nothing. A day counts only after it is over in every time zone and only if it
  began at least 24 hours after the commitment was created. A member at the per-day ceiling on three or more days is
  ignored for that commitment. Blocked people (for whoever evaluates) and deleted accounts are ignored; paused and rest days
  are neutral, never a miss.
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
  and does not try to (no device or network fingerprinting). The cost is real days over weeks, and the rewards are two pod
  decorations that are neither scarce nor sold. Anything scarcer or paid would need a different control (for example a
  verified-identity requirement) and must not be attached to these achievements.
- **Blocks are caller-relative.** Whether someone's days count depends on who evaluates (a block is between two people), so
  the first evaluation that unlocks wins and, once unlocked, it is visible to every member. Nothing in the unlock row names the
  blocked person.
