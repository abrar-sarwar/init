# HealthKit expansion, social accountability and achievements: plan and status

Branch `feature/healthkit-accountability` (worktree `~/dev/init-accountability`). Not merged.

## Audit (2026-12-01, from the repository)

- Health reads: steps, walking/running distance, workouts (count, minutes), sleep (`HealthKitTrackingProvider`);
  body mass and height, five dietary types (`HealthKitBodyAndNutrition.swift`). All read-only; no share types.
- **Nutrition discrepancy.** `AppContainer` wires `HealthKitNutrition`, which requests and reads five types
  (energy, protein, carbohydrate, fat, water). `HealthKitNutritionProvider` (three types, and what
  `docs/TRACKING.md` and `HealthAuthorizationTests` describe) is not wired anywhere. Resolved: the five-type reader is
  the only one; the three-type class was removed with its useful parts kept.
- Achievements already exist in `InItCore/Achievements` (stats-based, 213 lines); extend, don't replace.
- Milo wardrobe: `MiloCosmetics.swift`, `Rewards/CostumeTrack.swift`. Supabase migrations 0001-0014.
- Other live worktrees: redesign, social, health, circles, onboarding, glass, expansion. Overlap is likely in
  circles UI (Phase 2) and Milo costumes (Phase 4); rebase or coordinate before starting those.

## Integration base (decided 2026-12-01 from repository evidence)

- main (db74579) already contains the social, goal-period, nutrition, body and costume-consolidation work.
- `feature/init-integration` (main + onboarding/Milo redesign ADR 0015 + RPC fixes), clean worktree, is the newest
  candidate. Merged into this branch (7730427); TwoAccountUITests took the integration branch's later version.
- `init-health`, `init-social`, `init-redesign`, `init-expansion`: stale snapshots, already folded into main. Not used.
- `init-circles` (circle identity, migration 0015, CircleAvatar, CircleEditor) and `init-onboarding` are being written
  by other live sessions (init-bf / init-96 contacted). Do not edit them. Integrate circle identity after it commits.
- Migration numbers: 0015 reserved (circle identity). Group modes 0016, achievements 0017, rewards 0018, wrapped/prefs 0019.

## Status legend: NS not started, IP in progress, IMPL implemented, VER verified, BLOCKED

## Checklist

### Phase 1 Tracking
| Task | Status |
|---|---|
| TrackingRegistry, new Health sources, per-source permissions | VER (package tests, lint, iOS build) |
| Onboarding keeps its 4-type request (registry list + test) | VER |
| Nutrition: one canonical provider, purpose-specific permissions | VER (package tests, iOS build and type tests on simulator); real-device reads NOT verified |
| Activity rings, sleep consistency, weekly sleep trend | VER pure logic (package tests); ring query compiles for iOS, NOT run against real Health data |
| Optional RHR / HRV / VO2 max (private, off by default); respiratory rate skipped, see TRACKING.md | VER opt-in, wording, sharing (package tests); real readings NOT verified on a device |
| "Automatically tracked" card + per-integration disconnect | VER state and actions (package tests); visual and Dynamic Type check NOT done on a simulator by me |
| Rest days (existed), min/max thresholds, custom recurrence (existed), units, editable tracking | VER (package tests); limit goals deliberately earn no streaks or rewards yet |
| Sharing classes enforced in the app (challenges, totals, boards) | VER (package tests); no UI to review why a commitment was held back from a group yet |
| iOS-only HealthKit tests run on simulator | VER (see TRACKING.md); UI tests (XCUITest) not run |

### Phase 2 Circles
| Task | Status |
|---|---|
| Circle identity (pictures, creation) | BLOCKED on init-circles session; integrate when committed |
| Together / side-by-side / competitive engine, participation, expiry, consent, sharing classes (InItCore, in-memory + persisted store) | VER (package tests, lint) |
| Group commitment backend: migration 0016, RLS, SQL tests, contract tests, Supabase repositories | VER migration + 10 SQL test files on a local Postgres 17; Supabase repositories IMPL (compiled, parameter contract tested, not exercised over HTTP); not applied to any hosted database |
| Activity events, reactions, encouragement, preferences, unread counts (domain, stores, backend) | VER (package tests, SQL tests) |
| Group commitment detail, circle activity feed, Today circle summary + relevance ranking (new views, not wired into Today / Circles tab) | IMPL (compiled for iOS, view-model tests; previews not rendered; entry points listed in ADR 0017) |
| Group commitment creation flow, invitations (card on Today and the Circles tab), Today group section above circles, per-circle progress, manual check-in, participation controls; migration 0021; tracking-link seam (ADR 0022) | VER package tests, lint, SQL tests on a local Postgres 17, iOS compile; screens not run on a device or simulator; 0021 not applied to any hosted database |
| Today circle section; Circles tab redesign; circle detail hierarchy | NS |

### Phase 3 Achievements (ADR 0016)
| Task | Status |
|---|---|
| Event-driven, versioned, idempotent engine; 35-entry catalog (original nine kept); rest-day-safe streaks; anti-spam Encourager; Comeback; seasonal/annual windows as data | VER (package tests: per-achievement n-1 / n boundary, replay, out-of-order, backfill, version bump, rest days) |
| One `AchievementEventPublisher` wired into goal save, `CommitmentService` (entries, new period completions, focus sessions), circle create/join (wrapper, no Circles file touched), challenges (history replay) | VER (feature tests) except as noted below |
| Local persistence: file-backed ledger (events, unlocks, progress, unseen, sync queue), relaunch + concurrent-write tests | VER |
| Offline sync queue with exponential backoff + idempotency keys; cross-device reconcile (union, earliest wins) | VER against `FakeAchievementRemote`; NOT exercised against a live backend |
| Migration 0017 (definitions seeded, user_achievements, progress, events, RLS, server-checked unlock RPCs) | VER on a throwaway local Postgres 17 (supabase image): `supabase/tests/achievements.sql` passes, and fails when the visibility policy is loosened; NOT applied to any hosted database |
| `SupabaseAchievementRepository` | IMPL (parameter and row mapping tested; never called against PostgREST). Wired only when `syncsFriends` is on |
| Badge artwork (35 glyph drawings), five rarity plates, locked silhouettes with progress | VER (render tests, sheets reviewed in light and dark) |
| Gallery (recent, categories, collection ring, locked progress, featured, circle section) on Profile; detail with visibility + feature + ShareLink | VER on simulator via `AchievementsUITests` (see report) |
| Unlock celebration overlay + `AchievementCelebrationCoordinator` (queue from ledger, deferral during focus and editing) | VER (coordinator tests; simulator screenshot) |
| Encourager has no emitter yet (encouragement UI is Phase 2); `AchievementEventPublisher.encouragementSent` is ready | BLOCKED on Phase 2 |
| Health-derived unlocks (steps, distance, flights, mindful, verified workouts) evaluate from local tracking events at Today load and when Health data changes the Today screen; no server path accepts their inputs | VER (tests); needs a device with Health data to see it live |
| "Day One" / season dates are provisional (`AchievementSeason`) | open: set real release window |

### Phase 4 Milo (ADR 0018)
| Task | Status |
|---|---|
| `RewardCatalog` (51 definitions: id, kind, rarity, source, preview copy, requirement); 26 of 35 achievements linked via `rewardID`, every rare+ one; 19 new wardrobe items drawn in the existing layer system (6 hats, 5 accessories, 2 shoes, 3 backdrops, 2 decorations) + 3 faces reusing animation states + 4 profile frames/banners | VER (package tests: catalog integrity, every item renders differently from the plain Milo) |
| `RewardGrantService`: idempotent by grant key, concurrent/replay/relaunch tests, quiet backfill, legacy ownership adopted, server-eligible sources need server confirmation when a backend exists | VER (package tests incl. file-store relaunch and migration); NOT exercised against a live backend |
| `MiloGrowth` (6 stages, capped distinct sources, no decay/hunger/shame); "Milo's Best Friend" v2 wired to Sapling | VER (package tests: anti-farming, order-independence, monotonic, version keeps old unlocks) |
| Milo reactions (completed, 25/50/75%, circle challenge, achievement, cosmetic, growth stage, welcome back, upcoming) posted by publisher/centers into `MiloReactionFeed`; guilt-word scan | VER (package tests). Circle-challenge-completed has copy and a test but no emitter is wired yet |
| Wardrobe: owned / locked with requirement / New / equipped, locked preview on Milo, Profile section, Today and Milo tab consume reactions, growth row on Milo tab | VER (view-model tests; simulator UI tests, see report) |
| Migration 0018 (`reward_definitions`, `cosmetic_inventory`, `reward_grants`, `claim_reward`, achievement re-seed) + `supabase/tests/rewards.sql` | VER on a throwaway local Postgres 17 (supabase image); NOT applied to any hosted database |
| `SupabaseRewardRepository` | IMPL (parameter mapping tested; never called against PostgREST). Wired with the other server-side social features |
| Profile frames/banners drawn on the profile screen; earned circle decorations offered in the circle editor | NS (owned and listed in the wardrobe; applying them is an integration point, see ADR 0018) |

### Phase 5
| Task | Status |
|---|---|
| Wrapped weekly/monthly/yearly + share preview | Done (local only): see ADR 0019. Not done: server-side circle Wrapped, Health sleep and weight inputs wired from the app; Wrapped notification only tested with in-memory scheduler (not delivered on a device) |
| Preferences tables, RLS tests, two-account tests | NS |
| Security/privacy/concurrency review agents | NS |
| Screenshots, final report | NS |

## In-flight state (coordinator notes, updated 2026-12-01 ~18:00)

All four worker branches are MERGED into feature/healthkit-accountability (tip ce80fcf + docs), verified by the
coordinator on the merged tree with `make lint` (0 files need formatting; SwiftLint not installed, SwiftFormat only)
and `make package-test` (core 441, features 192, design 52, others 22/15/10/8 tests, no failures) and an iOS compile:
- Phase 1 (3897bee), Phase 2 backend + migration 0016 (442070a), Phase 3 + 0017 (204d41e),
  Wrapped (ce76cb0, device-local, no 0019), Phase 4 + 0018 (ce80fcf).
- Worker agents were stopped after reporting; none of their code has been read line by line by the coordinator.
  Independent review agents were launched (security/RLS, privacy/HealthKit, concurrency/architecture/performance).

Coordinator baseline UI run (simulator "InIt Coordinator", own device) on the merged tree before Phase 4/Wrapped:
17 of 43 UI tests done at ~18:00, 6 failures so far, all in circle / challenge / dashboard flows
(ChallengeUITests x2, CircleChatUITests, CirclesExploreUITests x2, DashboardUITests). Suspects: the achievement
celebration overlay blocking taps after join/create; the old Today celebration card removed (ChallengeUITests expects
"Game on" -> Cowboy Milo); CirclesExploreUITests `circle.visibility.inviteOnly`. Not yet confirmed whether any are
pre-existing. The machine is heavily loaded by other sessions (load average 50-300), so UI runs take ~2 min per test.

Still to do after review findings are fixed:
1. Circle identity from init-circles (init-bf, migration 0015): uncommitted at last check; merge when committed, then the
   Today circle section (CircleTodaySummaryCard, CircleRelevance.rank) and Circles tab / circle detail entry points
   (CircleActivityFeedView, GroupCommitmentDetailView) via CircleAvatarSlot. Note init-circles edits the same circle UI
   tests, so reconcile those test failures there.
2. Health-to-contribution bridge (reads `groupTrackingLinks`, ADR 0022; the creation + invite UI is done) (derived daily summaries via SharingPolicy);
   Encourager emitter; circle-challenge-completed Milo reaction emitter.
3. Phase 1 follow-ups: fold the old Health block in the goal editor into the tracking card; surface
   SharingPolicy.explanation; profile frames/banners drawn on Profile; earned decorations in the circle editor.
4. Full UI run green, fix regressions; screenshots of every new screen (gallery, celebration, wardrobe, Wrapped,
   Automatically tracked card, group commitment, feed) reviewed and fixed; Wrapped and Rewards UI tests unrun so far.
5. Two-account script against an own local stack; final report.

Decisions: Milo speaks in the rounded system font (owner confirmed; the Chalkboard line in the brief is stale).
Achievement default visibility: friends for non-health, private for health-derived. Day One / seasonal dates are
provisional. Nothing deployed; no migration applied to any hosted database.

## Review findings queue (from independent read-only reviewers, 2026-12-01; none yet fixed on this branch)

Batch 1 (code review; worker a70684b, resumed after an API outage): health day dating, double celebration, social events
re-sent, two achievement stores, history replay celebrating old facts, reward quiet/loud race, time-zone dedup keys,
ledger/tracking-store growth, backfill vs live focus, dead Today celebration card, duplicate Health block, magic sizes,
observer set. Status: IP.

Batch 2 (privacy review, client Swift; to start after batch 1 merges because it touches AchievementLedger):
- H1 ledger.setVisibility never syncs narrowing a health-derived achievement to private (server keeps `friends`).
- M1 CircleDetailView leaderboard uses the raw LeaderboardEngine.Input init (bypasses SharingPolicy; health-fed goals
  rank at 0%); make the raw init internal.
- M2 GroupChallengeSync sends gym-visit entries (location) with no consent; round recordedAt to the day.
- M3 equipping a health-unlocked cosmetic leaks a private achievement through synced milo_appearance.
- M4 WrappedBuilder health.sleep / health.weight / health.meals must be privateOnly.
- M5 local stores never wiped on sign-out/delete; sourceSwitches, gym locations and visits not per account; delete copy
  is false. (Account deletion on Supabase is unimplemented: pre-existing release blocker.)
- M6 HealthKit-sourced ProgressEntries live in the iCloud-backup "goals" file; exclude from backup or split.
- M7 Nutrition screen requests all five types; wire the per-measure request or correct docs/TRACKING.md.
- M8 keyword screen for weight-loss / calorie / fasting / body-composition competition (client and server).
- M9 publish_circle_activity must validate achievement visibility (when a publisher is wired).
- L1 usage string wording, L2 legacy step flow requests sleep, L3 WeightPlan "healthy range" copy, L5 server
  tracking_source_classes missing rings/insights/workout kinds, L6 circle Wrapped minimum 3 -> 5.
- App Store: privacy policy URL, in-app account deletion (5.1.1(v)), PrivacyInfo.xcprivacy, App Privacy labels:
  all missing; documented as release blockers.

Batch 3 (database security; worker a4acc32, resumed; migration 0019_authorization_hardening.sql): hide-name alias
reversible, standings and challenge_members read paths ignore hides_name, reward/achievement forgery via self-made
challenges and unenforced windows, can_see_challenge widening and ex-member visibility, forgeable activity feed,
deletion de-anonymisation, sensitive-metric classification trust, plus L1-L9. Status: IP.

## Review batch 1

Outcome of the first code-review batch (all confirmed against the code before changing it).

1. Health day dating: fixed. Day totals are dated with `TrackingEvent.dayStamp` (never the next midnight or the future); `dayKey` stays the identity; Wrapped filters health day totals by `dayKey` so older ledgers dated at the next midnight are still counted in the right week, month and year.
2. Double celebration: fixed. The coordinator remembers dismissed ids, so a refresh that read the ledger before `markCelebrated` landed cannot re-queue one.
3. Social events re-sent: fixed. The ledger persists `sharedEventKeys`; only facts the server has not accepted are sent, and a failed send is retried.
4. Two stores: fixed. `refresh` copies ledger unlocks missing from the repository, folds repository-only (legacy-rule) unlocks into the ledger, and reconciles rewards from the union.
5. History replays old facts: fixed. History is published with `celebrate: false`; a joined circle is dated by the circle's creation, a challenge contribution by the enrolment. Deferred remainder: a shared challenge target seen to be met before it ends has no earlier date than "now" (the first event per key is kept).
6. Reward quiet/loud race: fixed. Publishing and the quiet reward reconcile run through one `SerialGate`.
7. Time-zone dedup keys: fixed. Whole-day keys are `day-yyyy-MM-dd` / `night-yyyy-MM-dd`; a stored epoch-keyed event for the same day is absorbed (its key and id are kept so progress entries stay stable) and extra old copies are dropped. Limits: a zone jump over twelve hours can leave an old day unmatched; progress entries already imported from a dropped duplicate are not removed.
8. Performance: (a) fixed, `apply` skips evaluation when nothing changed and the catalog fingerprint is the same; (b) fixed, the ledger store writes only when the ledger was written to; (c) partly: `TrackingStoreData` events older than 400 days are pruned on sync (focus sessions kept); ledger health day totals are NOT pruned because lifetime sums (100,000 steps, 1,000 flights) are computed from them, so pruning would stall slow accumulators; deferred until a compacted per-month aggregate exists; (d) fixed, `recordSync` is one write per source per sync; (e) fixed for automatic callers (`skipIfSyncedWithin`, Today passes 120 s; an observer tick marks a source as having news).
9. Backfill vs live focus: fixed (timer entries under 60 s are not focus sessions).
10. Dead code: fixed. The Today celebration card, `celebration`, `dismissCelebration` and `celebrationRewards` are removed; no test or UI test referenced `today.celebration`.
11. Duplicate Health block: fixed. The card now carries `goal.health.status`, `goal.health.toggle` and `goal.health.connect` on the goal tracking page; the old block is gone and the gym section is intact. UI tests not run.
12. Tokens: fixed (new `Size` tokens; the wardrobe comment animation uses `Motion.snappy(reduceMotion:)`).
13. Observers: fixed. `changes()` follows the goals (re-read every 30 s) and coalesces ticks within 1.5 s.

## Review batch 2

Privacy review findings, each confirmed against the code before changing it. "Fixed" means a regression test was
added. SQL checks ran on a throwaway `ghcr.io/supabase/postgres:17.12.0.002` container with migrations 0001-0020 applied.

- **H1 narrowing a health-derived achievement to private: fixed.** The ledger now remembers which unlocks the server
  holds (`serverHeld`, set on a successful submit or when the server returns one). Narrowing queues a sync when the
  server may hold the row; an unlock that never reached the server just leaves the queue; a reconcile that finds the
  server wider than a local private choice queues the narrowing. A refused submit no longer counts as "held".
  Server: `submit_achievement_unlock` already updated the visibility of an existing row, but refuses a seasonal unlock
  once its grace week has passed, so 0020 adds `set_achievement_visibility` (own rows, updates only, never creates a
  row) and the client calls it first for a private unlock. SQL test: friends -> private -> the row reads private and a
  friend no longer sees it. Residual: a legacy health unlock widened before this change has no held marker, so
  narrowing it is assumed to need a sync (harmless: the update touches only an existing row).
- **M1 circle leaderboard: fixed.** `CircleDetailView` uses `LeaderboardEngine.Input(userID:ranked:)` (the policy
  initialiser) over (goal, snapshot) pairs; the raw initialiser is internal (tests use `@testable`). Health-fed goals
  (`CollectivePolicy.isHealthFed`) are left out of the member's shared goals and the board instead of reading 0%.
- **M2 group challenge contributions: fixed.** `GroupChallengeRules.contributions` filters goals through
  `SharingPolicy.mayContribute` (shared total for collective/parallel, individual ranking for competitive) and sends
  the start of the entry's day in the goal's time zone (clamped to the challenge start), not the visit's end time. The
  location usage string now says that only the day and a count are shared for a shared gym goal.
- **M3 Milo cosmetics from health achievements: fixed.** `ShareableLookProfileRepository` wraps the Supabase profile
  repository: the server copy of `miloAppearance` drops pieces whose source achievement is health-derived unless that
  achievement is shared; the owner's full look is kept in a local file (excluded from backups) and still shown.
  Changing an achievement's visibility re-saves the profile, so a narrowing withdraws the piece, and the wardrobe
  re-saves once on load to clean a look saved before this. Residual: other clients' older rows stay until their owner
  opens the app.
- **M4 Wrapped sleep, meals, weight: fixed.** All three are `.privateOnly`; a test forces them on and checks none is
  included.
- **M5 local stores: fixed, with limits.** Tracking data (source switches including insight opt-ins, saved gyms, visits,
  anchors) is per user id; a pre-existing flat file goes to the first account that signs in, once. `LocalDataWiping`
  (InItCore) is implemented by the goals, ledger, earned achievements, reward, Wrapped, dashboard, nutrition, health
  records and tracking stores. Sign-out wipes Health and location data (tracking, health records, nutrition, HealthKit
  check-ins on goals); a successful account deletion wipes everything above plus the Milo look copy; reminders are
  cleared by the existing `activate(for: nil)`. The delete copy lists what is removed from this device and says server
  data is not. Limits: with Supabase, `deleteAccount` still throws (server deletion is an App Store blocker, not done
  here), so nothing is wiped there; period completions are keyed by goal id only and are left as orphans; the local
  dev profile store is not wiped.
- **M6 HealthKit entries in backups: fixed.** HealthKit-sourced entries live in `goal-health-entries.json`
  (`excludedFromBackup`); the `goals` file holds none. An older file is migrated on first read.
- **M7 nutrition permission: fixed.** The screen asks per measure for what the saved targets use (a water target asks
  for `dietaryWater` only); all five are requested only from the explicit "Import everything" action, and imports read
  only the connected measures. `docs/TRACKING.md` updated. No goal in this build needs a nutrition measure, so the
  per-goal path is the target path.
- **M8 body wording: fixed on the client, and in 0020 for commitments.** `SensitiveMetricTag.detect` (whole words:
  weight/lbs/kg/pounds, calorie/kcal/diet, fast/fasting, body fat/BMI/waist/inches, sleep deprivation) refuses
  `competitive` for new group commitments and challenges and tags any new commitment so its numbers stay personal. The
  challenge editor disables the competitive choice. Stored commitments are not re-screened when decoded. A word screen
  can be wrong both ways: it only makes things stricter. `create_group_commitment` refuses ranking on the same words in
  the title and detail (SQL test); `create_group_challenge` has no such check (client-only).
- **M9 achievement feed events: fixed in 0020.** `publish_circle_activity` accepted any achievement id and title.
  `achievement_unlocked` now needs an unlock the caller holds that is not health-derived and not private, and the
  stored title is the catalog's.
- **L1 Health usage string: fixed.** Lists the categories read, read-only, no ads, and that a derived badge is shared
  only by choice.
- **L2 step flow: fixed for the step goal.** `HealthKitStepProvider.requestAccess` asks for steps only. Tracking
  Settings' "Connect Apple Health" still makes the same request as onboarding (steps, workouts, distance, sleep): it is
  the explicit "connect the basics" action and each source has its own switch below it; the screen now says exactly
  what it asks. Sleep stays in the onboarding list, which a regression test and `docs/TRACKING.md` pin; changing it is
  a product decision, deferred.
- **L3 weight copy: fixed** ("That target is lower than we can support here. A doctor or dietitian can help you choose
  one.").
- **L5 source classes: fixed in 0020**, with a contract test against `TrackingRegistry` for every source, rings,
  insights and per-kind workouts included.
- **L6 circle Wrapped: fixed.** Five contributors, and only members with at least one countable completion count as
  having shown up (and only their numbers are summed).
- **PrivacyInfo.xcprivacy: added** at `App/InIt/PrivacyInfo.xcprivacy`; XcodeGen puts it in the Resources phase without
  a `project.yml` change. See SECURITY.md for what is declared and what is unsure.


## UI test baseline (coordinator, 2026-12-01)

Pristine main (db74579), own simulator, 12 tests of the affected classes: 8 pass, 4 FAIL on main already:
CirclesExploreUITests.testCreateCircleShowsInviteCodeAndAppearsInList, DashboardUITests (both tests),
TrackingUITests.testAutomaticTrackingWithSampleData. These are not regressions from this branch.

Regressions that were ours (passed on main, failed on the merged branch), now fixed:
- The achievement celebration overlay covered the screen after creating/joining a circle or challenge, and the
  gallery redesign changed the "Game on" test's premise. UI helpers now clear a celebration before acting; the circle-
  created screen holds achievement celebrations; ChallengeUITests asserts the new gallery.
- Review batch 1 turned off celebration for the history replay, which silenced the first goal made in onboarding
  (it is celebrated only through that replay). Restored; the 2-day window keeps old facts quiet.
Re-run of the affected UI classes on the fixed tip: see the next section when finished.


## Final state (coordinator, 2026-12-02)

Branch `feature/healthkit-accountability`, worktree `~/dev/init-accountability`. Nothing merged to main, nothing pushed,
nothing deployed; no migration applied to any hosted database.

Verified by the coordinator on the final tip (06a10a9):
- `make lint`: 0 of 466 files need formatting (SwiftLint is not installed; SwiftFormat only).
- `make package-test`: all suites pass, 812 tests (core 476, features 220, design 52, persistence 30, supabase 16,
  config 10, composition 8, plus 0 in the empty first target).
- iOS-only HealthKit tests (`InItTrackingTests`, simulator): 8 tests pass.
- SQL tests (workers, own throwaway Postgres, migrations 0001-0014 + 0016-0020): every file in supabase/tests passed.
  The coordinator did not re-run them on the merged tree.
- UI tests on the merged branch, each passing at least once after the fixes: Achievements, Challenge (2), CircleChat,
  CirclesExplore (join), CircleIdentity (2), GoalEditor, GymGoalSetup (2), Rewards (2), Wrapped, Wardrobe, Milo,
  TabNavigation, OnboardingShowcase (2, earlier tip), Dashboard (previews). 

NOT verified on the final tip: the FULL UI suite. A full run was started at the final tip but the machine load
average was 100-500 from other sessions (a single UI test takes ~2 minutes even at low load; most timed out),
so it was stopped after 5 tests. Failing on pristine main already (not regressions): CirclesExplore create-circle,
Dashboard "TodayFromEmptyToPopulated...", Tracking "AutomaticTrackingWithSampleData" (and Dashboard previews flaked).
Not re-run on the final tip: AuthOnboarding, AppleHealthOnboarding, ChallengeTimer, Clips, DarkMode, DeveloperTools,
GoogleSignIn, TwoAccount (passed or were unaffected on earlier tips; batches 1-3 and the Today/circle wiring came after).
Re-run `make test` on a quiet machine before release.

Not built / known gaps:
- No create-group-commitment or invite UI (repositories and detail screen exist; nothing creates one in the app).
- Nothing turns Health/tracking data into group-commitment contributions (needs SharingPolicy consent path).
- Circle-challenge-completed Milo reaction has no emitter; circle achievements have no data source (gallery shows a
  labelled placeholder); profile frames/banners are owned but not drawn on Profile; earned decorations are not offered in
  the circle editor.
- Server-side account deletion on Supabase is unimplemented (pre-existing); privacy policy URL, App Privacy labels and
  App Store review notes are not done. PrivacyInfo.xcprivacy was added; its declarations need a human check.
- Day One / seasonal achievement dates are provisional. Device-evaluated achievements and their cosmetic rewards remain
  self-reported to the server by design (documented in docs/SECURITY.md).
- Health: nothing here has run against real Health data on an iPhone (rings, insights, stand hours, mindful minutes,
  workout kinds, nutrition per measure, observer queries, delayed sync). Camera and photo picker (circle identity) also
  need a device.


## Phase 6 (started 2026-12-02): complete the accountability experience

Release-candidate branch `release/accountability-rc1` in `~/dev/init-rc`. See docs/INTEGRATION_MATRIX.md.
Completion criterion (not yet met): create an account, onboard, join a circle with friends, create a shared commitment,
contribute automatically, earn a shared achievement, unlock a reward, equip it, and see it across authorized accounts.
Status of each item is tracked in the sections the workstreams append below.


### Automatic group contributions (2026-12-02, branch worktree-auto-group-contributions)

ADR 0021. `GroupContributionPlanner` (pure) derives the member's daily contributions from local tracking events;
`GroupContributionSyncService` sends only changed days after each tracking sync, with a per-user persisted outbox, backoff,
terminal refusals and purge on leave. Revisions need no new migration: `record_commitment_contribution` already upserts the
member's own day (0016/0019); the seven-day revision window is a client rule. Automatic aggregate wins for linked sources;
manual check-ins are for linked-manual only (`GroupContributionPrecedence`).
Integration still to do after merge: set `TrackingServices.groupContributions` and create the service in `AppContainer` with the
creation flow's `GroupCommitmentTrackingLinking` store; add `LocalGroupContributionOutboxStore` to `dataWipers.health`; have the
manual check-in path call `GroupContributionPrecedence.allowsManual`. Verified with fakes only, no real HealthKit data.

## W5 Supabase account deletion (migration 0025)
Status: implemented, verified on a throwaway Postgres (SQL tests) and package tests; not applied to any hosted database,
nothing deployed. Resolves the pre-existing App Store blocker "account deletion on Supabase is unimplemented" except for
the two deploy blockers below, and closes L8 (creator cascade).
- Server: `delete_my_account()` + `BEFORE DELETE` trigger on `auth.users` that hands over circles (oldest admin, else
  longest-standing member, else delete) and shared commitments (circle owner/admin, else longest-standing joined member,
  else delete), anonymises circle-wide feed events and join-request deciders, deletes the rest through the cascades, and
  ends all sessions. Data map and semantics: docs/SECURITY.md "Account deletion".
- Bugs found by the new test and fixed in 0025: `guard_circle_join_request_update` restored `decided_by`, so deleting
  anyone who had decided a join request failed; `circles.owner_id` and `group_challenges.creator_id` cascaded into other
  people's data (now RESTRICT after a handover).
- Client: `AuthRepository.deleteAccount` throws `AccountDeletionError` (offline / failed / notSignedIn);
  `SessionController.deleteAccount` is server first, wipe only on success, double-tap safe; typed-confirmation sheet with
  the exact copy; local development accounts still use the local repository.
- Honest limits: shared totals drop by the leaver's contributions; DM conversations vanish for both people; storage
  files of deleted circles need a cleanup job; Apple token revocation needs an Edge Function and secrets (both are
  deploy blockers in docs/DEPLOYMENT.md); an access token lives until it expires but is inert; focus-timer state keyed by
  goal id stays in UserDefaults; privacy policy URL and App Privacy labels still manual.

## Database verification (2026-12-02, branch w6-db-verification)
The release candidate's whole migration chain was run on a real local Supabase CLI 3.4.0 stack (Postgres 17.12, GoTrue v2.198.0,
PostgREST v16.6, storage-api v1.98.8, realtime v2.177.1, Kong 2.8.1; own project `w6verify`, ports 57100-57109, studio, imgproxy,
edge runtime, analytics, vector and mailpit off). Nothing hosted was touched. Procedure and ports: `supabase/README.md`.
- **Fresh chain:** `0001`-`0025` (no `0022`, harmless) apply in order with no error and no fix needed; `supabase db lint` is clean.
- **Upgrade:** a database at `0014` with real users and data (friendship, circle, goals, a legacy challenge with members and
  contributions, a message, a block) took `0015`-`0025` through `supabase migration up` with every table's rows and checksums
  unchanged; the rewritten functions (0016/0019/0021/0025) work on the old rows. Applying `0015` after `0016`+ needs
  `supabase db push --include-all` (plain `migration up` and `db push` refuse); the result equals a fresh chain exactly.
- **SQL tests:** all 19 files (the 18 existing plus new `tests/integration_chain.sql`) pass on the fresh chain on a real stack,
  re-run from a fresh `supabase db reset` after the last change. `integration_chain.sql` covers account deletion of a rich user
  across 0021/0023/0024, evaluation with blocked and deleted members, the 0021 cap and 0019 rules after 0025, and catalog checks.
- **Two-account API run:** 69 checks with real GoTrue sessions, all pass (`docs/TWO_ACCOUNT_VERIFICATION.md`).
- **Found:** F1 profile frames and banners cannot be owned through any client path (growth sources are never granted; ADR 0020
  leaves the decision open), so the equip feature is dead for real users until that is decided (medium, not security); F2
  `circle_identity.sql` leaked a PUBLIC-executable `public._t` into the database (fixed). No defect was found in any migration
  and no new migration was needed (`0026_integration_fixes.sql` was not created).
- **Not verified:** a hosted project (not touched by design); the iOS app against this stack (no simulators allowed); concurrency
  under real load; Storage object cleanup of deleted circles' avatars (the queue is filled, the service-side cleaner does not
  exist); email confirmation flows (confirmations are off locally); Sign in with Apple revocation.

## Integration of onboarding (2026-12-02, merge of `feature/onboarding-redesign` at 7522ae5)
The owner session declared 7522ae5 stable; exactly that commit was merged (not the later tip). The onboarding line is the newer
approved line for its own files, so conflicts in the flow, garden, Milo figure and art, `AuthFlowView` (phone sign-in by SMS code),
the tour layer and ADR 0015 took theirs; the RC's wiring, achievements, rewards, wardrobe and profile frames were kept. The list of
conflicted files and the decision for each is in `docs/INTEGRATION_MATRIX.md` ("Conflict resolutions").
- **First Leaf.** Their `CosmeticSlot.headLeaf`, `MiloAppearance.headLeafID` (old looks decode as `firstLeaf`, new ones as `none`),
  `FirstLeaf`, `SessionController.claimFirstLeaf` and the reveal sit beside our rewards. It is a local-only wardrobe item: it is in
  `CosmeticCatalog` (the wardrobe lists it, `sanitized` keeps it while owned, `shareable` passes it because it is not Health data),
  but not in `RewardCatalog` (`RewardCatalog.localOnlySlots`), so it has no reward definition, no claim and no row in the server
  seed (migrations 0018/0027); the seed pin test still compares the whole catalog, row for row. `.firstLeaf` stays in the legacy
  `AchievementCatalog.all` only (no rule, no server row), which is why "the original nine" now excludes it.
- **Apple Health in onboarding.** One rule: ask only for the readings the chosen commitments use, plus sleep only when the person
  turns on the optional, explained Sleep row (off by default). Nothing chosen and Sleep off means no Health prompt. Mechanism:
  `TrackingRegistry.onboardingHealthRequest` → `requestHealthAuthorization(for:)` → per-source `readTypes(for:)`; the fixed
  `onboardingHealthSources` list is retired. See docs/TRACKING.md.
- **Milo's voice.** `Typography.script*` (Chalkboard SE Bold) is the one place; Wrapped's outro and quiet-intro lines, the Wrapped share
  card sign-off and the owned reward preview line now use it, as the bubbles already did.
- **Not verified here:** no simulator or UI test was run (machine constraints). The onboarding branch's UI tests were merged
  unrun against the RC; `UITestSupport` keeps both sets of helpers. Run the full UI suite on a quiet machine before shipping.

## Phase 6 final state (internal alpha, 2026-12-02)
All workstreams are merged into `release/accountability-rc1`; see docs/INTEGRATION_MATRIX.md (final status, unverified tests, existing failures),
docs/ALPHA_INSTALL.md (exact install steps), docs/E2E_FLOW_VERIFICATION.md (the end-to-end run and its one failure) and docs/SECURITY.md.
The completion criterion was verified in the real app on the SIMULATOR against a real local backend with three accounts, using a debug-only stand-in
for the HealthKit read and a labelled time-travel harness for the multi-day circle achievement. It is NOT verified on a physical phone, with real
HealthKit, or against a hosted project. Alpha readiness is not production readiness.
