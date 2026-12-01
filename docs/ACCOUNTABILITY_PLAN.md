# HealthKit expansion, social accountability and achievements: plan and status

Branch `feature/healthkit-accountability` (worktree `~/dev/init-accountability`). Not merged.

## Audit (2026-12-01, from the repository)

- Health reads: steps, walking/running distance, workouts (count, minutes), sleep (`HealthKitTrackingProvider`);
  body mass and height, five dietary types (`HealthKitBodyAndNutrition.swift`). All read-only; no share types.
- **Nutrition discrepancy.** `AppContainer` wires `HealthKitNutrition`, which requests and reads five types
  (energy, protein, carbohydrate, fat, water). `HealthKitNutritionProvider` (three types, and what
  `docs/TRACKING.md` and `HealthAuthorizationTests` describe) is not wired anywhere. Decision needed: keep five
  and retire the three-type class, or narrow the wired one. Left unchanged here.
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
| Nutrition: one canonical provider, purpose-specific permissions | NS |
| Activity rings, sleep consistency, weekly sleep trend | NS |
| Optional RHR / HRV / VO2 max (private, off by default) | NS |
| "Automatically tracked" card + per-integration disconnect | NS |
| Rest days, min/max thresholds, custom recurrence, editable tracking | NS |
| Sharing classes enforced in the app (challenges, totals, boards) | NS |
| iOS-only HealthKit tests run on simulator | NS |

### Phase 2 Circles
| Task | Status |
|---|---|
| Circle identity (pictures, creation) | BLOCKED on init-circles session; integrate when committed |
| Together / side-by-side / competitive engine + backend (0016) | NS |
| Activity events, reactions, encouragement, preferences | NS |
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
