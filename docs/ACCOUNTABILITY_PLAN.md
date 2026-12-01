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

## Phase 1: tracking foundation

Done (this commit):
- `TrackingRegistry` (core, pure): commitment to source routing, plain-language permission reasons, and sharing
  class per source (sleep, active energy, stand hours are personal-only and never rankable).
- New sources: active energy, exercise minutes, flights climbed, stand hours, cycling and swimming distance,
  mindful minutes, and per-kind workouts (running, walking, cycling, swimming, strength, yoga).
- Health permission is now per source: a commitment requests only its own types. Onboarding still makes its one
  request for the original four types.

Not done in Phase 1: activity-ring completion, sleep consistency and weekly trends, optional resting HR / HRV /
VO2 max, the "Automatically tracked" card in commitment creation, per-integration disable switch, recurrence
extras (min/max thresholds, rest days, custom recurrence), applying deleted workouts, background delivery.

## Phases 2 to 5

Not started: Today circle section and Circles tab redesign, together/side-by-side/competitive modes, achievement
engine extension and gallery, Milo rewards, circle activity feed, Wrapped, migrations, two-account tests.
Each needs its own approved scope; Phases 2 and 4 collide with live work in other worktrees.
