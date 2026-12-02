# Integration matrix (release candidate `release/accountability-rc1`)

Inspected 2026-12-02 01:10 EST with `git worktree list`, `git log`, `git merge-tree` (no other worktree was modified).

| Branch (worktree) | Tip | State | Relation to the RC | Decision |
|---|---|---|---|---|
| feature/healthkit-accountability (init-accountability) | e5af7a6 | idle | the base | base |
| feature/circle-identity (init-circles) | 847f8f3 | idle, committed | +1 test-only commit over what was merged | merged, no conflicts |
| deploy/iphone-dev (init-deploy) | 87ba04a | idle | device deploy scripts, DEPLOYMENT.md, TodayView/ProfileView split so the screen fits a physical iPhone's 1 MB main-thread stack | merged. Conflicts: TodayView (kept their `loadedContent` split, dropped the dead celebration card), TwoAccountUITests (kept ours: newer, has tests 08/09) |
| feature/onboarding-redesign (init-onboarding) | 7522ae5 (declared stable; the live branch may be later) | merged | 15 commits ahead of the merge base, 176 files, 22 conflicts | MERGED at exactly 7522ae5; the onboarding line is authoritative for its own files; accountability changes kept on top. Anything the owner session commits after 7522ae5 is not in the RC and needs a re-merge |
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

## Conflict resolutions (merge of onboarding, final merged hash 7522ae5)
`git merge 7522ae5` into `release/accountability-rc1` (4809b93). 22 files conflicted. Policy: onboarding wins for its own files; the RC's
wiring and features are kept on top. Merge commit `5ba4011`.

| File | Kind | Resolution |
|---|---|---|
| App/InItUITests/OnboardingShowcaseUITests.swift | add/add | theirs |
| App/InItUITests/GoogleSignInUITests.swift | content | theirs (their flow: welcome doors, phone sign-in, ending) |
| App/InItUITests/UITestSupport.swift | content | both: their `finishEnding`, scene helpers and Health-step assertion (readings listed or "nothing to connect"), plus our `clearAchievementCelebration`, `dismissAchievementCelebrations`, tap/tab clearing a celebration first and `onboard(dismissCelebrations:)` |
| Packages/InItKit/Sources/InItComposition/AppContainer.swift | content | both: our `SupabaseAuthRepository(client:configuration:)` and all RC wiring, their `phoneAuth = supabaseAuth` |
| Packages/InItKit/Sources/InItCore/Milo/MiloInteraction.swift | content | theirs (scenes incl. `username` and `habit`, flow, haptics, `.sleepy` cue); their First Leaf pieces in the other core files merged cleanly |
| Packages/InItKit/Sources/InItDesignSystem/Milo/MiloFigure.swift | add/add | theirs |
| Packages/InItKit/Sources/InItDesignSystem/Onboarding/GardenState.swift | add/add | theirs |
| Packages/InItKit/Sources/InItDesignSystem/Onboarding/GardenView.swift | add/add | theirs |
| Packages/InItKit/Sources/InItFeatures/Auth/AuthFlowView.swift | content | theirs (phone sign-in by SMS code) |
| Packages/InItKit/Sources/InItFeatures/Developer/DeveloperToolsView.swift | content | theirs (garden preview, `.habit` title) |
| Packages/InItKit/Sources/InItFeatures/Developer/GardenStory.swift | add/add | theirs |
| Packages/InItKit/Sources/InItFeatures/Onboarding/OnboardingArt.swift | add/add | theirs |
| Packages/InItKit/Sources/InItFeatures/Onboarding/OnboardingFlowView.swift | content | theirs, then the optional Sleep row and the rewritten Health subtitle (see docs/TRACKING.md) |
| Packages/InItKit/Sources/InItFeatures/Onboarding/OnboardingScenes.swift | content | theirs |
| Packages/InItKit/Sources/InItFeatures/Onboarding/OnboardingViewModel.swift | content | theirs, then `wantsSleep`, `offersOptionalSleep` and `healthSourcesToRequest` via `TrackingRegistry.onboardingHealthRequest` |
| Packages/InItKit/Sources/InItFeatures/Profile/ProfileView.swift | content | ours (the split `settingsRowsTop/Bottom` that keeps the physical-device stack small) plus their "Replay the tour" row, moved into `settingsRowsBottom` |
| Packages/InItKit/Sources/InItFeatures/Today/TodayView.swift | content | ours (`loadedContent` split) plus their two `tutorialTarget` marks |
| Packages/InItKit/Tests/InItCoreTests/MiloInteractionTests.swift | content | theirs (new flow, `.curious` cue on removing an interest) |
| Packages/InItKit/Tests/InItDesignSystemTests/RenderSheetTests.swift | add/add | theirs |
| Packages/InItKit/Tests/InItFeaturesTests/OnboardingTests.swift | content | theirs; Health tests extended (see below) |
| docs/adr/0015-onboarding-garden-and-milo-character.md | add/add | theirs (the RC's own 0015 was the circle-identity migration number; no ADR 0015 existed in the RC) |
| docs/adr/README.md | content | one table with unique numbers 0001-0024 (0013 and 0014 were listed as bullets, now table rows); 0015 is onboarding's, 0016-0024 ours |

Follow-up edits that were not textual conflicts: the First Leaf is a local-only cosmetic (`RewardCatalog.localOnlySlots`), so reward tests and
the "original nine achievements" test exclude it, and a test pins that rule; `project.yml` merged without a conflict (one Camera and one Health
usage string, no duplicates). Anything committed on the onboarding branch after 7522ae5 is not included.


## Branches seen after the RC was cut (2026-12-02)
| Branch | Based on | Decision |
|---|---|---|
| feature/goal-matching-focus (~/dev/init-focus, migration 0030) | an older RC commit (ff3a410) | NOT merged into rc1: the owner asked this phase to avoid unrelated features, and it touches TodayView, the achievement engine/definitions, AppDependencies/AppContainer, Goal and the goal editor, which have all moved. Suggested: rebase onto the RC tip after the RC is reported and review it as its own change. It must keep FocusHomeView inside the Today `loadedContent`/`lowerSections` split (1 MB device main-thread stack). |
| feature/onboarding-redesign after 7522ae5 | | a larger visual redesign is queued by its owner; rc1 stays on 7522ae5 (approved look, green theme, Chalkboard SE Bold Milo voice). |
