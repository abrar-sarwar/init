# Onboarding integration readiness

Branch: `feature/onboarding-redesign` (worktree `~/dev/init-onboarding`). Nothing here has been merged
and no other worktree was modified. The file lists behind these tables are in `integration/`.

## What commit `ac1c9a1` contains

`ac1c9a1` has 37 files, all in onboarding, the Milo character, their tests and ADR 0015. Nothing
unrelated was included.

| Origin | Files | Evidence |
|---|---|---|
| Earlier session ("init-be"): garden, `MiloFigure`/`MiloProps`, `InterestArt`, scenes, Developer previews, ADR 0015 | 31 | `init-integration` already carries the same files as commit `08b1045` ("snapshot of init-be's uncommitted work") and `5eaef76`. `integration/snapshot.files` |
| This work, new files | 6: `LifetimeScene`, `LifetimeTimeline`, `OnboardingEnding`, `MiloFlourish` (haptics), `GardenSlotTests`, `TimelapseTimelineTests` | in `ac1c9a1.files` but not in `snapshot.files` |
| This work, edits on top of the snapshot | the remaining differences against `08b1045` | `integration/delta-vs-integration-snapshot.txt` |

Later commits on this branch add leaf pairs, the redesigned finale, the foreground-active clock,
Chalkboard SE for Milo, and the Developer Tools scrubber. See `git log`.

## Overlap with the other worktrees

| Worktree / branch | State | Overlap with onboarding |
|---|---|---|
| `init-integration` (`feature/init-integration`, `/private/tmp/init-integration`) | 9 commits ahead of `d7d70c9`, clean | **Already contains the earlier onboarding snapshot** (`08b1045`, merge `5eaef76`) and `390a629` ("Growing" row on the ending). Overlaps 12 files with this branch, notably `GardenState`, `GardenView`, `OnboardingViewModel`, `OnboardingFlowView`, `OnboardingScenes`, `MiloInteraction`, `UITestSupport`, `GoogleSignInUITests`, `OnboardingShowcaseUITests`, `DeveloperToolsView`, `docs/adr/README.md` |
| `init-accountability` (`feature/healthkit-accountability`) | 25 commits ahead of `main`, clean; merged on top of the integration branch | Same snapshot files, plus its own tracking and circles changes. Onboarding files are the same overlap as above |
| `init-circles` (`feature/circle-identity`) | no commits, 37 uncommitted files | `DeveloperToolsView.swift` and `docs/adr/README.md` only |
| `init-social` (`feature/social-focus-challenges`) | 3 commits plus 46 uncommitted | `DeveloperToolsView.swift` only (uncommitted); older onboarding snapshots committed |
| `init-health` (`feature/health-goals-milo-costumes`) | 1 commit plus 32 uncommitted | no uncommitted overlap; its committed onboarding and Milo files predate the snapshot |
| `init-redesign` (`feature/pea-pod-redesign`) | 137 uncommitted files | 16 overlapping files; it is the **source** the earlier snapshot was taken from. Do not merge it separately: its uncommitted tree is superseded |
| `init-expansion`, `init-glass` | clean or nearly clean | none |

## Recommended order

1. **`init-integration` first.** It already holds the earlier onboarding snapshot, so it is the trunk.
2. **`init-accountability`** (HealthKit and tracking). Per its owner it is built on the integration branch, so it comes next with no onboarding conflict beyond what integration already resolved.
3. **This branch**, rebased onto the result of 1 and 2. The real delta to apply is the 22-file difference against `08b1045` plus the later commits. Expect textual conflicts in the 12 files above; the integration branch's own edits (`390a629`) touch `GardenView`, `OnboardingFlowView` and `OnboardingScenes`, which this branch also changed, so resolve those by hand and keep both.
4. **`init-circles`**, last of the active branches. Its overlap is `DeveloperToolsView.swift` (this branch adds the ending scrubber and four accessibility identifiers there) and the ADR index.
5. `init-social` and `init-health` leftovers after that, only if the integration branch does not already include them. Check before merging; do not merge `init-redesign`.

## Things to check when integrating

- **ADR number 0015** is taken by the onboarding ADR. The circle-identity work reserved *migration* 0015, which is a different numbering; confirm neither side renumbers the ADR.
- **`UITestSupport`**: this branch adds `finishEnding(in:)`. Every test that taps `onboarding.continue` on the ready scene must call it, because the button no longer exists until the time-lapse finishes (about 17 seconds, or 9 with Reduce Motion). Check tests added on other branches.
- **`MiloHaptic`** gained `soft`, `medium` and `heavy`. Any `switch` over it elsewhere must handle them.
- **`Typography.script*`** now uses Chalkboard SE Bold; `SpeechBubble`, `ShareCard` and `MiloFigure`'s sign all read it.
- **Developer Tools**: the ending scrubber (`Jump` menu and slider) and `debugEndingOverride` are inside `#if DEBUG`; confirm a Release build compiles them out.
- **UI tests that finish onboarding** (`createAccountAndOnboard`) are now slower by the ending's length.

## V3 additions to check when integrating (stable commit `7522ae5`)

- **New shared-file touches**: `RootView`/`RootTabView` (tutorial layer, First Leaf reveal cover, replay), tags in `TodayView`, `CirclesView`, `FriendsView`, `ProfileView` (plus a "Replay the tour" row), `AuthFlowView` (phone button), `AppDependencies.phoneAuth`, `AppContainer` wiring.
- **Cosmetics**: new `CosmeticSlot.headLeaf`; `MiloAppearance.headLeafID` and `currentVersion = 2` (older stored looks decode as leaf shown); `PodRosterTests`/`CosmeticsTests` slot counts changed. `PodRoster.portable(nil)` shows the leaf.
- **Health**: `AppleHealthAuthorizing.requestHealthAuthorization(for:)` (scoped, with a default extension); `HealthKitTrackingProvider.readTypes(for:)`. Reconcile with any other scoping mechanism: there must be one.
- **Onboarding order**: meetMilo, name, username, interests, firstGoal, appleHealth, circles, friends, habit, ready. UI helpers assume it.
- **UI tests**: `UITestSupport.launchFresh` adds `--ui-test-no-tour` unless `showsTour`; the Health step helper accepts "nothing to count" or listed readings; `finishEnding` still required before `onboarding.continue`.
- **Debug only**: `--ui-test-ending-demo`, `--ui-test-ending-time`, `--ui-test-no-tour`, frame probe, Jump menu. All `#if DEBUG`.
- Typography.script* is Chalkboard SE Bold; default theme untouched in V3.
