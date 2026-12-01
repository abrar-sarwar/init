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

### Phase 3 Achievements
| Task | Status |
|---|---|
| Event-driven, versioned, idempotent engine; full catalog | NS |
| Persistence + backend (0017), offline reconcile | NS |
| Gallery, artwork, rarity, unlock celebration | NS |

### Phase 4 Milo
| Task | Status |
|---|---|
| Reward catalog tied to achievements, duplicate-proof grants (0018) | NS |
| Wardrobe locked/owned/new, reactions, circle decorations | NS |

### Phase 5
| Task | Status |
|---|---|
| Wrapped weekly/monthly/yearly + share preview | NS |
| Preferences tables, RLS tests, two-account tests | NS |
| Security/privacy/concurrency review agents | NS |
| Screenshots, final report | NS |

## In-flight state (update as work lands)

Started 2026-12-01 ~15:10 from 676f872. Three parallel agents, each in its own isolated worktree branch, to be merged
into feature/healthkit-accountability by the coordinator:
- Phase 1 remainder (tracking): nutrition consolidation, rings, sleep consistency, optional insights, tracking card,
  commitment config, sharing-class enforcement.
- Phase 3 (achievements engine, gallery, celebration, migration 0017).
- Phase 2 backend (group modes, activity feed, reactions, prefs, migration 0016; UI in new files only).

Next, after merge: Phase 4 (reward catalog 0018, wardrobe, Milo reactions) needs the achievement engine; Phase 5
(Wrapped 0019, preferences, review agents, screenshots) needs everything. Circle identity from init-circles
(init-bf, migration 0015) must be merged before the Today circle section and Circles tab redesign, which reuse
`CircleAvatar(circle, size:)`. init-bf will message when committed; check `git -C ~/dev/init-circles log` too.
