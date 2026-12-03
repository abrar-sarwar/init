# Stabilization report

Branch `stabilize/core` in worktree `~/dev/init-stabilize`, cut from `main` at 30027c9 (= `release/alpha-1`). Nothing is
merged into `main`, pushed or deployed.

## Repository audit (2026-12-03)

- **Integration base.** `main` and `release/alpha-1` are the same commit and contain every feature branch and agent
  worktree branch (all report 0 commits ahead of `main`). Not merged: `feature/onboarding-v4` (1 commit, and uncommitted
  finale work being edited live in `~/dev/init-onboarding`), `fix/xcode26-typecheck` (1 commit), and three old branches from
  2026-11-30 (`feature/social-focus-challenges` +3, `feature/health-goals-milo-costumes` +1, plus uncommitted work in
  `~/dev/init-social` and `~/dev/init-health`). None of these were touched.
- **Persistence.** Personal goals, entries and completion records are device-local (`LocalGoalRepository`,
  `LocalCompletionRepository`). There is no Supabase goal table, so personal goals do not sync across devices today.
  Circles, group commitments, focus rooms, achievements and rewards do use the server.
- **Milo** is rule-based (`RuleBasedMiloProvider`). `MiloModelProvider.isLiveModel` exists, but no model integration does.
- **Baseline tests on untouched `main`:** 1,269 package tests, 3 failing (`PodFeatureTests`). Root cause: the test clock
  (`DevelopmentFixtures.referenceDate`, frozen at 2026-12-03 09:00 UTC) and goals made with the default `createdAt: Date()`.
  From that moment onward, wall-clock "now" is later than the frozen clock, so each goal starts after its own entries and
  they are ignored. It is a test time bomb, not a product bug. Fixed by pinning those goals to the world's clock. A design-system
  test failed in one baseline run and passed in the next: flaky, not yet investigated.

## Phase 1: goals, completion and check-ins

| # | Existing behavior | Expected | Root cause | Severity | Status |
|---|---|---|---|---|---|
| 1.1 | "Gym, 5 sessions a week": five taps on Monday complete the week | 5 distinct days | Weekly counts summed every entry; there was no per-day rule | High | Fixed: `GoalTarget.countsOncePerDay`, applied once in `CommitmentCalendar.countable` |
| 1.2 | Reported: logging past the target without a celebration | One celebration per completed period | **Not reproduced on the row or sheet paths**: with the old code the reaction feed still delivers Milo's completion reaction (test run with the old line restored). Most likely explanation is 1.1: several taps on one day "completed" the week early, so the real later sessions earned nothing. The goal-page path is not yet checked | Medium | Hardened, not "fixed": `CommitmentService.log` returns the completions it wrote and Today celebrates on that directly, instead of depending on feed ordering |
| 1.3 | Rapid taps on a count goal's row each add an entry | One tap → one entry | No in-flight guard; random ids per tap | Medium | Fixed: per-goal in-flight guard on Today; stable per-day ids for day-counted goals; sheet `save()` re-entrancy guard |
| 1.4 | Step goal tracked by Apple Health shows a "+" and is in the Check in menu; its dashboard tile opens a check-in sheet | No manual input for measured automatic sources | Check-in controls keyed on metric only | High | Fixed: `TrackingPolicy`; automatic rows show a "tracked" mark; tiles open the goal page; service refuses manual entries |
| 1.5 | Check in menu lists every open goal | Only goals that need the person | Same as 1.4 | Medium | Fixed: `TodayViewModel.needsAction` |
| 1.6 | Meal and Log quick actions on Today | Activity log and meals in Settings; goal history on the goal page | Product decision | Low | Done: Profile > Settings has "Activity & history" and "Meals & water". No data removed. A dashboard tile the person added still opens them |
| 1.7 | Completed weekly goal could still take an ordinary quick check-in | No ordinary check-in once complete | `quickEntry` didn't consult status | Medium | Fixed: the quick check-in is absorbed when the period is complete. Extra activity can still be logged from the goal page and never completes twice |

Already correct, verified by tests rather than changed: period boundaries in the goal's own time zone (DST-safe), week start
from the device calendar, resets (there is no countdown: periods are derived from "now"), one completion record per goal
and period, and one check-off per period for yes/no goals.

### Not done in Phase 1 (and why)
- **Empty state for "everything is tracked automatically".** The Check in button already disappears when nothing needs
  action. A dedicated empty-state line was not added; UI copy should be agreed first.
- **Editor control for "count once per day".** The default covers gym/workout/visit/day units. Exposing the switch belongs
  with the New Goal rework (Phase 5.2), where "Advanced options" is being designed anyway.
- **Collective totals, challenges and Wrapped** still sum raw entries for day-counted goals (ADR 0031, Consequences).
- **Cross-device sync of personal goals** does not exist (see Audit). Stable entry ids make it idempotent when it is built.
- **Haptics on completion** come from `MiloReaction.haptic = .success` (existing). Not verified on a device.

### Verification
- `swift test`: 1,279 tests, 0 failures (new: `GoalCompletionStabilizationTests`, 10 tests covering spec items 1–5).
- `make lint`: clean.
- `make build` for the iOS simulator: succeeded.
- UI: `DashboardUITests` (2 tests) passed on a dedicated simulator ("InIt Stabilize", iPhone 17 Pro, iOS 27.2). They cover
  quick check-in, dashboard editing, persistence after relaunch, and the activity log opened from Settings.
  Screenshots: `docs/verification/stabilization/phase1/` (Today with Health-tracked goals: no check-in buttons; Today with
  manual goals: buttons and Check in kept).
- Runtime warnings seen during that run, for later phases: "Invalid frame dimension (negative or non-finite)" (Phase 10) and
  "Publishing changes from background threads" (Phase 11).
- Fix-proving checks: the rapid-tap test fails with the in-flight guard removed. The celebration test passes with the old
  line restored, which is why 1.2 is reported as not reproduced.
- Not verified: physical device, real HealthKit, multi-device.

## Inventory for later phases (located, not yet reproduced)
- **Settings** is a block inside `ProfileView` (Appearance & theme, Health & location access, Friends, Appearance, Replay
  the tour, then Sign out / Delete account). There is no notification, privacy or support section yet (Phase 6.2).
- **Notifications:** only per-circle preferences exist; no global categories, no quiet hours. Local notifications are scheduled
  for reminders, Wrapped and focus (`InItTracking/Local*Scheduler`, `LocalFocusNotifier`). There is no completion notification
  (Phases 7.1 and 7.2).
- **HealthKit:** `HKObserverQuery` runs only in the foreground; `enableBackgroundDelivery` is not used (Phase 7.3). Queries
  are confined to `InItTracking` providers and are not issued from views.
- **Dashboard editing** already supports reorder, remove, add and reset, and persists per account (Phase 8 is mostly audit).
- **Profile photo and banner** use `PhotosPicker` and are only downscaled; there is no crop. A crop view exists for circles
  (`CircleCropView`) and can likely be reused (Phase 6.1).
- **Duplicate goals:** no check runs before creation. `GoalSuggestion.matches(goalTitle:)` and `GoalMatchingEngine` are
  reusable pieces (Phase 4).
- **Objectives and supporting commitments:** no model exists (Phase 3).
- **Emoji in UI strings:** about 28 files match an emoji range scan; the list still has to be checked by eye (Phase 9).
- **Health & Fitness goals** in New Goal is a `Menu` inside the form: tappable, but it doesn't look it (Phase 2.3).
- **Possible overflow:** the check-in sheet's row of seven duration chips has no wrapping (Phase 10, to reproduce).

## Dependencies between fixes
`TrackingPolicy` (1.4) is the base for: the health dashboard tile behavior (2.2), New Goal's "how should InIt track it" step
(5.2), the completion-notification event source (7.1), and duplicate detection by tracking source (4). Completion results
from `CommitmentService.log` (1.2) are the hook for the centralized completion event (7.1).
