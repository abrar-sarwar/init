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
2. Group commitment creation + invite UI; Health-to-contribution bridge (derived daily summaries via SharingPolicy);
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
