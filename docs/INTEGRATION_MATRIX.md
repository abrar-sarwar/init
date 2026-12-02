# Development baseline: `main` (2026-12-02)

**`main` is the integrated development baseline.** New feature branches start from `main`. It contains, in order:
the accountability release candidate (`release/accountability-rc1`, tip `02078bd`), the onboarding redesign
(`feature/onboarding-v4`, tip `e94e61b`, which includes `feature/onboarding-redesign`), circle identity, Goal Matching and
Focus Mode 2.0 (`feature/goal-matching-focus`), and the Focus button at the top of Today. Migrations run `0001` to `0030`
(`0030_goal_matching_focus.sql`). ADR numbers: `0030-goal-matching-and-focus-2` (the candidate already had a `0021`).

| Check on the integrated tree | Result |
|---|---|
| `make lint` | clean |
| `make package-test` | all package suites pass (core 683, features 386 and the rest) |
| Migrations `0001` to `0030` on a disposable local Postgres, then 24 of the 25 SQL suites (incl. `goal_matching`, 27 checks) | pass |
| `supabase/tests/integration_chain.sql` | **fails on the bare local Postgres image: "FK scan looked at only 49 columns" (needs 50). It fails identically on `release/accountability-rc1` alone, before this merge; the candidate's notes record it passing on a real Supabase stack. Not re-run on a real stack here** |
| App build, `InIt-Development` Debug, for the simulator and for a generic iOS device (code signing off) | both build. **Not run on a physical iPhone.** Install the **Release-Development** configuration on a phone (Debug overflowed the 1 MB main-thread stack there; see `docs/ALPHA_INSTALL.md`) |
| Hosted Supabase | **no migration applied**; hosted projects are still at their previous state |

**Existing branches and worktrees are untouched.** Reconcile each one with `main` on purpose (merge `main` into the branch, or
rebase onto it) and expect conflicts in `AppContainer.swift`, `TodayView.swift`, `ProfileView.swift` and the ADR index. Do not
delete or force-push over them.

---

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


## Final status of the release candidate (2026-12-02)
Branch `release/accountability-rc1` in `~/dev/init-rc` (tip recorded in `git log`; last full verification at `c860287`, later commits are documentation only).

| Stream | Where it came from | State |
|---|---|---|
| Phases 1-5 (tracking, circles/group modes, achievements, Milo rewards, Wrapped) | feature/healthkit-accountability e5af7a6 | merged |
| circle identity | feature/circle-identity 847f8f3 | merged |
| device deploy scripts + Today/Profile split for the device stack | deploy/iphone-dev 87ba04a | merged |
| onboarding V3 (garden, tour, First Leaf, phone sign-in, Chalkboard SE Bold Milo voice) | feature/onboarding-redesign 7522ae5 (final stable 47c9464 has identical source, docs only) | merged at 7522ae5 |
| group commitment create/invite flow (0021), automatic contributions, circle achievements (0023), profile frames/banners (0024), account deletion (0025), verifiable profile rewards (0027), review fixes (0028), shared circles (0029), device docs/SwiftLint | worker branches | merged |
| end-to-end flow tests and fixes, test seam for Health | w9-e2e-flow, w11-e2e-shared-circles | merged |
| LAN dev backend for the owner's phone, scripts/alpha-backend.sh | this branch | merged |
| goal matching + focus (migration 0030) | feature/goal-matching-focus (~/dev/init-focus) | NOT merged: outside this phase's scope; rebase onto the RC to review it separately |
| onboarding V4 (visual redesign) | feature/onboarding-v4 (owner session, not started) | NOT merged |
| Old stale snapshots (liquid-glass, pea-pod-redesign, product-expansion, social-focus, health-goals, recovered/*) | | not used |
| Worker worktrees under `~/dev/init/.claude/worktrees/*` (branches `worktree-*`, `fix-*`, `w6`..`w11`) | | merged work only; safe to delete when you no longer need the history |

Migrations in the RC: `0001`-`0029` with `0022` intentionally absent (the CLI does not need a contiguous sequence). `0030` belongs to the unmerged focus branch.

## Unverified tests and existing failures (alpha scope: the full UI regression suite is deferred)
| Item | Status |
|---|---|
| Full UI suite on the final build | **not run.** Only these classes were run (all passing in their final runs): AccountabilityFlowUITests (flow + tours), Achievements, Challenge, CircleChat, CircleIdentity, CirclesExplore (join), GoalEditor, GymGoalSetup, Rewards, Wrapped, Wardrobe, Milo, TabNavigation, OnboardingShowcase (earlier tip), Dashboard (previews), the onboarding tour/leaf/Health tests (by their owner on 7522ae5). |
| Not run on the final build | AuthOnboarding, AppleHealthOnboarding, ChallengeTimer, Clips, DarkMode, DeveloperTools, GoogleSignIn, TwoAccount, Tracking (2), Dashboard (check-in), CirclesExplore (create) and anything added by other sessions |
| Fails on pristine main (analysed, not fixed here) | CirclesExploreUITests.testCreateCircle... (stale: raw tap below the fold), DashboardUITests.testTodayFromEmptyToPopulatedAndRearranged (undetermined by reading: possible Today `load()` reload race = product), DashboardUITests.testDeveloperPreviewsOfDashboardsAndCircles (flaky/stale), TrackingUITests.testAutomaticTrackingWithSampleData (stale: combined accessibility label). Details in docs/PHASE6_COORDINATION.md |
| Failed in the last flow run | AccountabilityFlowUITests.test09: Alex's first device did not present the circle celebration ('shown once') although the unlock existed and appeared on a fresh device; cause not found |
| iOS-only HealthKit tests | 8 pass on a simulator (earlier tip); not re-run on the final build |
| SwiftLint | installed (0.65.1); reports a large baseline (identifier names, line length, a rule that disagrees with SwiftFormat); not a gate; policy files untouched |
| Concurrency warnings | 83 Swift main-actor isolation warnings in the iOS device build (none in the macOS package build) |


## `release/alpha-1`: the build installed on the owner's phone (2026-12-02)
`release/accountability-rc1` (02078bd) is preserved untouched. `release/alpha-1` (worktree `~/dev/init-alpha`) is the same tree plus the two most recent
UI/feature lines, merged at their committed tips so the owner can see the latest work:

| Merged | Tip | Conflicts and resolution |
|---|---|---|
| feature/onboarding-v4 (visual redesign, Appearance setting, tour controls at the bottom) | e94e61b | `ProfileView`: kept the release candidate's device-stack split (`settingsRowsBottom`) and added V4's Appearance row to it. `TutorialOverlay`: V4's placement (controls band at the bottom) with the release candidate's design tokens; new token `Overlay.controlsBand` replaces V4's literal dark pill. |
| feature/goal-matching-focus (Focus Mode 2.0, goal matching, migration 0030) | 1f410bb | `AppContainer`: kept both sets of wiring (focus rooms + Focus session store/history; goal discovery + group commitments). ADR renumbered 0021 -> 0030 (0021 is automatic group contributions). |

Both were still being edited by their owner sessions (uncommitted work exists in their worktrees: only the committed tips are included). Verified: package build, lint, and targeted
tests (container wiring, configuration, tour, focus, matching, schema contract: 152 tests). NOT run: the full package suite and any UI test on this branch.
The local alpha backend applied all 30 migrations (0001-0029 and 0030). Installation-related changes: `scripts/alpha-backend.sh`, private-network HTTP in development builds,
`NSLocalNetworkUsageDescription`, `docs/ALPHA_INSTALL.md`.
