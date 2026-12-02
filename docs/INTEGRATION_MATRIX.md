# Integration matrix (release candidate `release/accountability-rc1`)

Inspected 2026-12-02 01:10 EST with `git worktree list`, `git log`, `git merge-tree` (no other worktree was modified).

| Branch (worktree) | Tip | State | Relation to the RC | Decision |
|---|---|---|---|---|
| feature/healthkit-accountability (init-accountability) | e5af7a6 | idle | the base | base |
| feature/circle-identity (init-circles) | 847f8f3 | idle, committed | +1 test-only commit over what was merged | merged, no conflicts |
| deploy/iphone-dev (init-deploy) | 87ba04a | idle | device deploy scripts, DEPLOYMENT.md, TodayView/ProfileView split so the screen fits a physical iPhone's 1 MB main-thread stack | merged. Conflicts: TodayView (kept their `loadedContent` split, dropped the dead celebration card), TwoAccountUITests (kept ours: newer, has tests 08/09) |
| feature/onboarding-redesign (init-onboarding) | 81ee7cc and moving | LIVE (committing, 8 dirty files) | 14 commits ahead, 174 files, 19 predicted conflicts (add/add of the garden and Milo-figure snapshot files, OnboardingScenes/FlowView/ViewModel, AuthFlowView, UITestSupport, MiloInteraction, tests, ADR 0015) | merge a fixed commit; the onboarding line is authoritative for its own files; re-apply the accountability changes on top; re-merge if it moves |
| feature/init-integration (/private/tmp/init-integration) | 3d0dbf1 | idle | already contained | none |
| main (init) | db74579 | idle | already contained | none |
| feature/liquid-glass, feature/pea-pod-redesign, feature/product-expansion, feature/social-focus-challenges, feature/health-goals-milo-costumes, recovered/01-01-schema | old | stale snapshots | folded into main earlier | not used |

## Design decisions applied
- Milo's speech font: Chalkboard SE Bold for his dialogue only (`Typography.script*`, one place). Source: ADR 0015 (onboarding branch,
  "Chalkboard SE Bold again ... after the owner's later request", 2026-12-01 ~20:00 EST) and the owner's briefs of 2026-12-01/02.
  The earlier rounded-system-font decision (2026-11-30) is superseded.
- Default green theme and the latest onboarding/Milo assets come from the onboarding branch; they are not overwritten.
- Migration numbers: 0015 circle identity, 0016-0020 accountability, 0021+ phase 6.

## Phase 6 workstreams and migration numbers
| # | Workstream | Migration |
|---|---|---|
| W-onb | merge onboarding into the RC; sleep optional in onboarding | none |
| W1 | group commitment creation, invitations, participation, Today/Circles surfacing | 0021 if needed |
| W2 | automatic group contributions (Health -> derived daily aggregates) | 0022 if needed |
| W3 | circle achievements | 0023 |
| W4 | profile frames and banners (render, equip, sync, authorization) | 0024 |
| W5 | Supabase account deletion | 0025 |
| W6 | fresh and upgrade migration chain, SQL security tests, two-account tests | none |
| W7 | iPhone readiness: signing, entitlements, Supabase and Google config, device checklist; SwiftLint | none |
