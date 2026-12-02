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

