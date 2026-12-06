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
| 1.1 | "Gym, 5 sessions a week": five taps on Monday complete the week | 5 distinct days | Weekly counts summed every entry; there was no per-day rule | High | Fixed: `GoalTarget.countsOncePerDay`, applied once in `CommitmentCalendar.qualifying` (renamed from `countable`); since Phase 2 every other feature reads the same function too (ADR 0032) |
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
- **Empty state for "everything is tracked automatically".** Done in the Phase 1 corrections below.
- **Editor control for "count once per day".** The default covers gym/workout/visit/day units. Exposing the switch belongs
  with the New Goal rework (Phase 5.2), where "Advanced options" is being designed anyway.
- **Collective totals, challenges and Wrapped** still summed raw entries. Fixed in the Phase 1 corrections (ADR 0032).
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

## Phase 1 corrections (owner review, 2026-12-03)

| # | Issue | Root cause | Fix | Evidence |
|---|---|---|---|---|
| C1 | ADR 0031 approved; a workout logged by hand and then imported from Apple Health counted twice | The manual fallback and the import are different entries on the same day | On a day the device recorded a workout or visit, a manual fallback on an occasion-source goal no longer qualifies. Both entries stay in the history | `QualifyingActivityTests.manualThenImportedWorkout` |
| C2 | Five gym taps on Monday: 1/5 on the goal, but 5/5 in a circle, 5 in a challenge, 5 days in Wrapped | Each feature summed raw entries itself | Four layers (recorded, qualifying, progress, completion events), each a single source. Circles, challenges, costume rewards, Wrapped and the activity log read `CommitmentCalendar.qualifying`. Wrapped shows "1 check-in counted, 5 logged in all". Raw data untouched (ADR 0032) | `QualifyingActivityTests` (7 tests: goal, circle, challenge, rewards and log, Wrapped, redelivery, manual-then-imported) |
| C3 | No empty state when everything left is automatic | — | `TodayViewModel.CheckInState`: `noGoals` (Milo's empty-state card, which points at New goal since Phase 8), `allDone` (existing subtitle), `needsAction`, `caughtUp` ("You're all caught up!" / "InIt is automatically tracking your remaining goals.", small Milo), `trackingUnavailable` (names the sources, opens tracking settings). Caught-up is shown only when every open goal is automatic and its source can deliver (enabled, and authorized or sample data) | 5 tests in `HealthStabilizationTests`; UI: `today.caughtUp` on both simulators |
| C4 | Missing celebration (1.2), second investigation | See matrix below | Several completions found by one load get one Milo celebration (previously one per load, drained over several loads). Completions arriving without a tap are notified once. A manual check-in is never also notified | Matrix below |

### Celebration matrix (C4)

| Scenario | Completion record | Milo celebration | Notification | Test |
|---|---|---|---|---|
| Manual completion (row, sheet) | once | once | none (celebrated in place) | Phase 1 `celebratesOnce`, `sheetCelebration`; `manualCompletionIsNotNotified` |
| Weekly completion (fifth day) | once (`w:2026-12-06`) | once | none | `weeklyGymCountsDistinctDays` |
| Automatically tracked, found on load | once | once | once | `closedAppCompletion` |
| Apple Health progress while the app was closed | once, on next open | once | once, if under 12 h old | `closedAppCompletion`, `staleCompletionIsQuiet` |
| Reconciled again on a later open | no new record | none | none | `closedAppCompletion` (second and third load) |
| Several goals completed at once | one each | **one** combined | one each | `simultaneousCompletions` |
| Shared goal (group commitment) | server side | circle achievement celebration (existing) | existing circle notifications | **Not re-verified in this pass**: needs the live backend (`AccountabilityFlowUITests` test09/10, not run) |

Deduplication is by identity at every layer:

- completion records use `goal|periodKey`;
- notifications use the same id, and the local scheduler skips an id it already delivered;
- achievements are a fold over idempotent events;
- Milo's feed keys reactions by event.

**1.2 is still not reproduced.** Every path above celebrates exactly once with the old and the new code, except
simultaneous completions, which previously celebrated one goal per load. The most likely original cause remains 1.1
(the week "completed" early on a burst of taps, so the real fifth session had nothing to celebrate). It stays open for
owner retesting on a device. No later report should mark it fixed without a reproduction.

## Phase 2: Apple Health

| # | Item | What was there | Change | Evidence |
|---|---|---|---|---|
| 2.1 | Daily activity without a goal | Dashboard health tiles existed and could read sources no goal uses, but were only suggested for goals | Today's steps are shown by default once Apple Health is really connected (not sample data). An "Active energy" tile was added. Steps, distance, exercise, workouts, sleep and active energy are all addable in Edit Dashboard; only steps by default. **Weight is not a dashboard reading**: there is no body-mass source, and adding one means a new Health permission. Deferred, see below | UI: `health-01-steps-without-a-goal` |
| 2.2 | Source recommendation in the editor | The editor already turned Apple Health on for a new goal when Health was connected and a reading fit, but only after the person set unit and amount by hand | `TypedGoalShape` reads the name: "Walk 10,000 steps every day" is 10,000 steps, daily; "Gym 3 times a week" is 3 sessions, weekly; "10k steps", "1 hour", "30 km a month" also work. The existing tracking default then picks Apple Health and says so in the options summary ("tracked with Apple Health"). Anything the person sets by hand wins | `HealthGoalRulesTests.typedShape` (6 cases), `editorInfersStepGoal`, `editorRespectsChoices`; UI: `health-02-new-goal-from-words` |
| 2.3 | Existing activity | Importer rule was right (today counts, earlier days don't). **Bug found on the simulator:** a goal made within 2 minutes of the dashboard reading steps showed 0 | A sync that skips the device read still imports stored readings into goals. `Goal.targetSince`: a target edit never completes earlier periods; costume rewards count only days from the edit. Editing no longer resets a goal's day-counting choice. A new goal never completes days before it existed, so nothing is backdated | `sameDayActivityCounts`, `noRetroactiveCompletion`, `targetEditIsNotRetroactive`, `goalMadeRightAfterTheDashboardRead` (fails with the old skip), `editorKeepsDayCounting`; UI asserts 6,200 on the goal page |
| 2.4 | Health & Fitness section | A `Menu` styled as a green text label | The same `Menu`, as a row: icon, title, one line of explanation, the system's up-down chevron. No extra buttons | UI: `health-02-new-goal-from-words` |
| 2.5 | HealthKit audit | See below | One bug fixed (2.3). Repeated reads were already bounded | — |
| 2.6 | Completion events and notifications | No completion notification existed | `ReminderScheduling.announce` (the existing notification protocol; no new service). `LocalGoalReminderScheduler` delivers it with the completion id. Sensitive categories are never named on the lock screen. Settings, categories and quiet hours stay in Phase 7 | `announcementWording`, completion matrix above |
| — | Goal page for measured goals | "Check in" button, and calendar days opened a check-in sheet | The button reads "Tracked by Apple Health", disabled; calendar days don't open a sheet. Occasion and manual goals unchanged | UI: `health-04-goal-page-tracked` |

### HealthKit optimization audit (2.5)

| Area | Finding | Action |
|---|---|---|
| Repeated queries | Today's load syncs with a 2-minute skip window; observers mark a source dirty, which overrides the window; "Sync now" always reads | Kept. Fixed the skip window also skipping the import (2.3) |
| Observers | One `HKObserverQuery` per source a goal or group commitment uses, started and stopped as goals change. Ticks coalesced over 1.5 s, so launch reloads once | Kept. Dashboard-only sources (steps without a goal) are not observed; they refresh on Today's load. Noted for Phase 7 |
| Background delivery | `enableBackgroundDelivery` not used; needs an entitlement and device verification | Not enabled. "Closed app" means "reconciled on next open", now with a notification. Phase 7.3 |
| Cancellation | Observer streams stop their query on termination; the coordinator cancels observers for sources no longer wanted | Kept |
| Aggregation and source dedup | Daily totals use `HKStatisticsCollectionQuery` with `.cumulativeSum`, which merges iPhone and Watch samples itself. Workouts use an anchored query. Sleep merges overlapping intervals | Kept; device check 4 in TRACKING.md |
| Date boundaries and time zones | Days are read in the device calendar and keyed by calendar day (`day-yyyy-MM-dd`), not by instant. Goals compute periods in their own time zone. Stamps are midday, never "now" | Kept |
| Missing data | A day without samples gives no event; "no data" is never zero | Kept |
| Permissions | Requested only from an explicit action, scoped to the sources asked for | Kept |
| Main thread | All reads use async query descriptors off the main actor | Kept. "Publishing changes from background threads" (Phase 1 run) is still to trace in Phase 11 |
| Redundancy | `StepSync` (legacy step goals saved without a source) reads today's steps on each load, beside the coordinator | **Kept, deliberately.** Migrating those goals would count today twice (different entry ids). It only runs when such goals exist. A one-off migration with id mapping belongs with goal sync |

### Personal-goal sync: what it would require (not built)

Personal goals, entries and completion records are device-local today. A sync would need:

1. **Remote persistence.** Tables for goals, entries and completion records, owned by `auth.uid()`, with row-level security
   at least as strict as circles (ADR 0029). Archived goals stay archived.
2. **Progress sync.** Push and pull entries since a server cursor. Entries are immutable except by id, so last-writer-wins
   per id is enough.
3. **Offline writes.** A local outbox like the group-contribution outbox (ADR 0021), retried with backoff, never blocking the UI.
4. **Conflict resolution.**
   - Goal edits: field-level last-writer-wins with `updatedAt`.
   - Target changes: carry `targetSince`.
   - Deletes: tombstones.
5. **Idempotent records.** Already in place:
   - manual day check-ins: `dayCheckInID`;
   - yes/no check-offs: `checkOffID`;
   - imports: `StableID(goal|source|day)`;
   - completions: `goal|periodKey`.

   The same thing written on two devices is one row.
6. **Cross-device completion dedup.** The completion id is the period, so two devices completing the same day upsert one
   record. Notifications use the same id, so a device that pulls a completion it didn't make doesn't announce it as new
   (this needs the "fresh" rule to also check who completed it).
7. **Access control.** Visibility and `sharesProgress` stay authoritative on the server. Circle progress keeps going
   through group commitments, not through personal rows.
8. **Account switching.** Local stores are already per account (reminders, anchors, dashboards). Sync must scope its
   cursor and outbox per account and clear on sign-out.
9. **Raw Apple Health data stays on the device.** Only derived entries (a day's total toward a goal) would sync, and only
   for the owner. The raw samples and the tracking store never leave the device. Group contributions already follow this
   rule (ADR 0021).

This needs its own plan and ADR before any migration. Nothing in Phase 2 depends on it.

### Performance (measured, not estimated)

The probe ran in a debug build, because the release configuration doesn't compile on macOS. An existing developer-only
file, `FocusMatchingPreviewLab.swift`, uses SwiftUI without its platform guard. That is unrelated to this work and noted
for Phase 11. The probe used 12 goals of four shapes with two entries a day for a year (8,760 entries) and 7 runs each;
the table gives medians.

| Measurement | Phase 1 (eecb517) | Phase 2, first version | Phase 2, final |
|---|---|---|---|
| Today `load()` | 610 ms | 666 ms | 614 ms |
| Engine: snapshot + completions for all 12 goals | 152 ms | 172 ms | 141 ms |

The single-source rule first cost about 13%. Rewriting `qualifying` removed that: it dedupes in one pass, and it compares
dates before building id strings, which the old sort built on every comparison. The engine ended 7% faster than before;
Today's load is unchanged (within noise). The probe isn't committed; nothing is claimed beyond these numbers. Device
battery and frame timing are not measured (Phase 11).

### Decisions made without asking (reversible)

- Steps are on Today by default only after Apple Health is really connected, which counts as asking. Every other health
  tile stays opt-in.
- Completion notifications are sent only within 12 hours of the completion: a morning notification about yesterday
  isn't news.
- A sensitive goal's notification says "You kept a commitment today" and doesn't name it.
- "Gym 3 times" without a period means a week.
- Weight on the dashboard is deferred: it needs a new Health read type and permission.

### Not done in Phase 2 (and why)
- **Weight on the dashboard.** No body-mass source exists yet. It needs a new HealthKit read type and permission, which
  is its own decision.
- **HealthKit background delivery.** It needs an entitlement and device testing (Phase 7.3). A completion while the app
  is closed is found on the next open, and announced then.
- **Dashboard-only sources (steps with no goal) are not observed live.** They refresh each time Today loads.
- **Legacy `StepSync`** is kept (see the audit). Its migration belongs with goal sync.
- **Seen on screen, left for later phases.**
  - Today's subtitle reads "1 to go · 0 done" next to the caught-up card. That's accurate, because the goal isn't
    complete, but the two read oddly together (Phase 5, native simplification).
  - The goal page counts a Health import as "1 Check-ins" (Phase 5).

### Verification (Phase 1 corrections and Phase 2)
- `swift test`: **1,306 tests**. The first two full runs had 0 failures. The last three failed only
  `InItDesignSystemTests/LifetimePerformanceTests` ("Frame cost and element counts", median time-lapse frame under
  120 ms): once while three simulators were busy, and twice after, while other sessions were active on the machine.
  Run on its own, it passes (3 of 3).
  - It measures wall-clock rendering in a module this work doesn't change (no diff in `InItDesignSystem`), and the audit
    already recorded a flaky design-system test on untouched `main`.
  - **Not proven against the baseline.** A full run on the Phase 1 code (Phase 2 stashed) sat idle in SwiftPM for 86
    minutes without starting its tests and was stopped. The work was restored intact.
  - Treat it as open: a robust threshold, or a serial run for timing tests, belongs to Phase 11 or 13.
  - Machine load during these last runs was measured at **197 / 271 / 317** (1, 5 and 15-minute load averages, 10
    cores), from other sessions' simulators and builds. That is consistent with every timing-dependent failure in this
    section.

  New tests:
  - `QualifyingActivityTests` (7);
  - `HealthGoalRulesTests` (8 tests, 15 cases);
  - `HealthStabilizationTests` (13);
  - one added assertion in `GoalCompletionStabilizationTests`.
- Fix-proving checks: each of these fixes was disabled in turn, and its test failed:
  - the combined celebration;
  - `targetSince`;
  - the announce flag;
  - importing after a skipped read.
- `make lint`: clean. iOS simulator build (`InIt-Development`): succeeded.
- UI, new: `HealthStabilizationUITests` **passed on iPhone SE (3rd gen) and iPhone 18 Pro Max**, iOS 27.2, on my own
  simulators. It covers today's steps without a goal, the editor filling a goal from its name, the caught-up card, the
  goal page lock, and existing steps counting toward a new goal. It also caught two bugs that the package tests missed:
  "Tracked by Steps", and steps not reaching a goal made right after a read. Screenshots:
  `docs/verification/stabilization/phase2/{compact,large}/`.
- UI, existing tests on the SE:
  - passed: `AuthOnboardingUITests` (3, onboarding still works), `GoalEditorUITests`,
    `GymGoalSetupUITests.testGymGoalShowsAppleHealthAndTakesTheGym`, `DashboardUITests.testDeveloperPreviews…`,
    `InItTests` (4);
  - failed: `AppleHealthOnboardingUITests` (2). They **fail identically on the Phase 1 commit eecb517**, so they predate
    this work. Their fixed list of reading titles doesn't match what the Health step lists for a running goal (Phase 13).

- UI, baseline comparison on the iPhone SE. Each test ran alone on the SE, with a 10-minute limit, on the Phase 1
  commit eecb517 and then on this work:

  | Test | eecb517 (Phase 1) | Phase 2 | Verdict |
  |---|---|---|---|
  | `DashboardUITests.testTodayFromEmptyToPopulatedAndRearranged` | fails: "the dashboard arrangement is kept" | same failure | Predates Phase 2, SE only. **Passes on the 18 Pro Max** with Phase 2. After the relaunch the water tile is below the fold on the small screen. Test issue, Phase 13 |
  | `GymGoalSetupUITests.testOtherWorkoutGoalsAreNotHandedAGymForm` | fails: "missing button onboarding.health.connect" | same failure | Predates Phase 2. With no goal, onboarding's Health step says there's nothing to count and offers no Connect button, which the test expects. Onboarding isn't touched by this work |
  | `TrackingUITests.testAutomaticTrackingWithSampleData` | fails: no keyboard focus on the unit field | unstable on the SE before reaching the editor: the onboarding Health-step assertion, or stalls on the animated garden | Predates Phase 2 on the SE. See below for the Max |

- **`TrackingUITests.testAutomaticTrackingWithSampleData` was updated for an intended behaviour change, not disabled.**
  The name "Walk 8000 steps" now fills in 8,000 and "steps". The test used to type both values into empty fields, and
  appended them to the pre-filled ones. It now checks that the name filled them in, which tests the new behaviour.
  On the 18 Pro Max the updated test got past onboarding to the editor once, and failed only at the old typing step,
  which led to this update. The two reruns of the updated version never reached the editor: one timed out in account
  creation after 34 minutes, the other stalled past its time limit after 48 minutes. **The updated test is not verified
  on a simulator.** What it checks (a name filling in amount and unit) is covered by `HealthStabilizationUITests`, which
  passed on both sizes, and by the package test `editorInfersStepGoal`.
- `TrackingUITests.testFocusTimerSurvivesRelaunchAndLogsProgress`: passed on the 18 Pro Max.
- **Simulator conditions.** Several runs made while three simulators shared the machine ended in "Timed out while
  evaluating UI query" or event-synthesis timeouts, with tests taking 30 to 60 minutes. Those runs count as no result.
  Only runs made alone are reported above.

### Overlap with the notification-system branch (for whoever merges)
`feature/notification-system` (worktree `~/dev/init-notifications`, another session, ADR 0034) has uncommitted edits to
the same files this pass changed for completion announcements:

- `Reminders.swift`
- `LocalGoalReminderScheduler.swift`
- `CommitmentService.swift`
- `TodayViewModel.swift`

That branch also adds a notification domain and a delivery policy. When the two are merged:

- `CompletionAnnouncement` should become one kind of notification in that domain, delivered under its policy (quiet
  hours, categories).
- These rules should be kept:
  - the id is the completion's own;
  - announce only within 12 hours;
  - never for a check-in the person made;
  - sensitive goals are not named.

  `HealthStabilizationTests` covers them.
- `ReminderScheduling.announce` is the smallest hook that could ship without that branch. It is not meant to be a second
  notification system.

Nothing in that worktree was opened for editing or changed.

- Not verified: physical device, real HealthKit, delivered notifications (the simulator test records them through the
  protocol), two devices. Device steps 13–16 were added to `docs/TRACKING.md`.

## Phase 7: notifications (audit and integration plan)
Phase 7 overlaps `feature/notification-system` (another session, worktree `~/dev/init-notifications`, commits 3f1bb43
and f8c7bfe, ADR 0034, migration 0032). That branch already builds most of 7.2. Rebuilding it here would create the
second notification architecture the spec forbids, so this pass doesn't.

| Requirement | Where it stands | Where |
|---|---|---|
| 7.1 Automatic completion notification ("You hit 10,000 steps today!"), with a short Milo line | **Done** (Phase 2). Announced once per completion id, only within 12 hours, never for a check-in the person made (that one is celebrated in the app), and sensitive goals are unnamed | `CompletionAnnouncement`, `ReminderScheduling.announce`, `HealthStabilizationTests` |
| 7.1 One completion-event system for automatic and manual goals | **Done** (ADR 0032): every completion is a `PeriodCompletion` recorded once by `CommitmentService.settle` | ADR 0032 |
| 7.1 No duplicate notification per period | **Done**: the identifier is the completion id; delivered ones are skipped | `LocalGoalReminderScheduler.announce` |
| 7.2 Categories, granular settings, quiet hours, permission handling | **Built on the other branch**: `NotificationPolicy` (quiet hours hold lock-screen deliveries), `NotificationPreferences`, settings, center, push routing | `feature/notification-system` |
| 7.3 Missed completions reconciled in the foreground | **Done**: Today's load settles every goal and announces fresh completions | `TodayViewModel.load` |
| 7.3 HealthKit background delivery | **Blocked** on the HealthKit background-delivery entitlement and a physical device. `HKObserverQuery` runs only in the foreground today. No exact real-time notification is promised | `docs/TRACKING.md` device checks |
| Remote push | **Blocked** on APNs credentials and deploying the other branch's `send-push` function. Local notifications don't need them | the other branch |

**Merge plan, rehearsed in a throwaway worktree that has since been removed.** Merging f8c7bfe into this branch
conflicts in two places:

- `CommitmentService.settle` needs both lines, because they do different things:
  - this branch's per-goal completion announcement;
  - the other branch's `DailyCompletionNotifier`, the in-app "all done for today".
- The ADR index needs one row each.

After merging, `CompletionAnnouncement` should be delivered through `NotificationPolicy`, so that quiet hours and the
category toggle apply to it. Its id, freshness, no-manual and unnamed-sensitive rules stay. The merge was **not done**,
for two reasons:

- that branch is another session's work, and it has uncommitted edits in progress;
- merging another session's branch needs the owner's approval.

## Phases 3 and 4: objectives, Milo's commitments and similar goals (commit bd73762, ADR 0035)
| Requirement | Done | How | Verified by |
|---|---|---|---|
| 3.1 Outcome vs commitment | Yes | `GoalObjective.recognize`: 9 outcomes, each needing an improving verb. A name with an amount and unit is a commitment | `GoalObjectiveTests` (10 outcomes recognised; 11 names, such as "Walk 8000 steps", "Fitness habit 0" and "Cardio", not) |
| 3.1 No goals without approval | Yes | Milo's 2–4 commitments start unpicked; "Not now" makes the goal alone; the button says "Create goal and N more" | `suggestionsNeedApproval`, `dismissingSuggestions` |
| 3.2 Connected goals | Yes | `Goal.objectiveID` (optional, no migration). The goal page shows "Part of" and "Working toward this", linked both ways | `pickedCommitmentsAreLinked`, `oldGoalsDecode` |
| 3.2 Reuse, don't duplicate | Yes | A recommendation covered by an active goal shows "You already have this. Link it"; linking changes only the link | `existingGoalIsLinked` (the target is unchanged) |
| 3.3 Weight | Mostly existed | The existing weight plan already gave optional current and target weight, a trend chart, Apple Health import and manual weigh-ins. Added: the weight objective offers that setup (optional) and the "Eat balanced meals" check-in. No calories or meal logging | `weightAdviceIsBalanced`; no simulator screenshot yet |
| 3.4 Conditional onboarding | Yes, minimal | Typing an outcome in onboarding swaps the idea list for its commitments ("Back to my ideas" returns). There are no extra questions or scenes, so the animations are untouched. Weight details are asked in the editor or on the goal's page, never in onboarding | `onboardingOffersCommitments`; a reading goal gets nothing (`readingGoalGetsNoWeightSetup`) |
| 3.5 Milo intelligence | Rule-based | Deterministic and offline. No AI integration is claimed. The AI foundation (ADR 0033) is on another branch and switched off | — |
| 4 Warn before creating | Yes | `GoalSimilarity` compares what is measured and the rhythm. Native dialog: edit existing, use existing, create separate, cancel. Never merges | `duplicateIsRaisedFirst` (nothing saved while deciding, the existing goal is byte-identical afterwards) |
| 4 Legitimate overlaps | Yes | Daily steps and weekly runs, daily and weekly steps, and "Learn guitar" and "Learn Spanish" can all coexist | `distinctGoalsCoexist`, `distinctGoalsSaveDirectly` |
| 4 Every creation path | Partly | Covered: editor, Health & Fitness templates (the editor), Milo's recommendations (reuse), Milo chat and clip journeys (sent to the editor). Onboarding keeps its existing same-title reuse. Circles and goal matching create no personal goals, so they have nothing to check | Editor paths tested; the Milo chat and clip routing is **not covered by a test or the simulator** |

- **A bug caught by the full suite:** the first word list treated "Fitness habit 0" as an outcome, which broke the
  onboarding eight-commitments test. Fixed by requiring a verb such as "improve" or "get". The word lists are
  deliberately small: a miss means no suggestion, never a wrong goal.
- **Not yet done for these phases:** simulator screenshots of the objective card and the similar-goal dialog, and a UI
  test. Both are planned with the next simulator pass.

## Phase 10: layout overflow (challenges, discover, circles, goals, check-ins)
Scope: Challenges (list, detail, join sheet, editor, group editor/detail, sponsored), Discover, Circle details and editor,
Goal details, New Goal (layout only), the check-in sheet, the focus timer, and group commitments. Today, Profile, Settings,
Onboarding and icons belong to other passes and were not touched.

The root cause behind "screens extend past the edge for no reason": a child that reports more width than its column
(a non-wrapping row of `fixedSize` chips, or a fill-mode image framed only by height) makes the whole `VStack` inside the
`ScrollView` wider than the screen. The stack is then centred, so content is cut on **both** sides, including text that
has nothing to do with the culprit.

| Screen | Issue | Root cause | Fix | Verified by |
|---|---|---|---|---|
| Check-in sheet (duration goals) | Seven duration chips (about 490 pt) are wider than any phone, so the sheet runs off both edges | `HStack` of `fixedSize` `SelectableChip`s | `FlowLayout` (wraps), extracted as `DurationPresetChips` | `LayoutOverflowTests.checkInDurationsFit` (the shipped view) |
| New challenge with friends (`GroupChallengeEditor`) | "Together / Side by side / Friendly competition" (about 440 pt) overflow on every phone | Same: chip `HStack` | `FlowLayout`, extracted as `ChallengeKindChips` | `challengeKindsFit` (the shipped view) |
| Challenge detail | A wide cover photo pushes the page sideways | `RemoteImage` (fill) framed only by height reports its aspect width | `Color.clear` frame with the photo as an overlay, clipped | `wideCoverStaysInColumn` |
| Circle details header | Same for a wide circle banner (`.frame(maxWidth: .infinity)` does not cap a wider child) | Same | Same | `wideCoverStaysInColumn` (same pattern) |
| Goal details hero | Area and visibility chips beside the 84 pt ring: "Habit reduction" + "Circles" is about 215 pt with about 203 pt available on an SE | Chip `HStack` (and "Done for this period" on its own line) | `FlowLayout`, now holding all three chips | Width arithmetic; same pattern as the tests above |
| Group commitment detail | Reached milestones (25/50/75/100 %) beside the ring are about 280 pt with about 190 pt available | Chip `HStack` | `FlowLayout` | Width arithmetic |
| Group commitment detail | "Pause / Rest tomorrow / Leave" squeezed into two-line labels on compact phones | Three padded buttons on one row | `ViewThatFits`: one row when it fits, otherwise Leave on its own line | Code review only |
| Focus timer sheet | With a session running (three buttons), a notice or large text, an SE does not have the height: the content spills past the top and bottom | A non-scrolling `VStack` holding a fixed 268 pt ring | The title and ring scroll (`.scrollBounceBehavior(.basedOnSize)`). Start/Pause, Finish and Cancel are pinned in `.safeAreaInset(edge: .bottom)` | Code review only (needs the simulator) |
| Circle created celebration | Avatar, name, 260 pt stage, bubble and two buttons are about 580 pt, more than an SE sheet has | Non-scrolling `VStack` with `maxHeight: .infinity` | Invite and Enter are pinned in `.safeAreaInset(edge: .bottom)`. Above them, `ScrollsWhenNeeded` (new, `InItFeatures/Shared`) fills the remaining height so the spacers still centre the pod, and scrolls only when the content is taller | Code review only (needs the simulator) |
| Every chip and `FlowLayout` user | One chip wider than the whole row (a long label at accessibility sizes) still drew past the edge | `Chip` and `SelectableChip` were `.fixedSize()` and ignored the width they were offered | Chips compress: one line, `.truncationMode(.tail)`, `.fixedSize(horizontal: false, vertical: true)`, plus `.layoutPriority(1)` so text beside a chip still gives way first, as before. `FlowLayout` offers an oversized item the row width and reports what the item really takes, so its minimum is the widest item's compressed width, never 0 | `placedChipsStayInside` (placed frames, probed with anchors), `probeCatchesRigidChip` (a `.fixedSize()` chip is caught past the edge), `flowBesideButtonDoesNotOverlap`, `flowMinimumIsNotZero`, `chipsKeepIdealWidthWithRoom` (same width as before at default sizes) |

Suspects checked and left alone (not real overflow):
- Explore/Discover rails (`SponsoredChallengeCard` 210 pt, `TrendingTile` 168 pt, category chips, circle section chips) are inside horizontal `ScrollView`s, so they scroll by design.
- `Spacing.tabBarClearance` (28 pt) on Circles, circle detail, goal detail, the circle editor and group commitments is a gap only. The bar itself is cleared once by `clearingFloatingTabBar()` (a navigation-controller safe-area inset). That is not counted twice.
- Challenge detail `.padding(.bottom, Spacing.xxl)` is a gap of the same kind. The pushed screen inherits the stack's inset.
- `GoalEditorView` already handles this: segmented choices share the width and wrap at accessibility sizes, the form scrolls only when needed, and the save bar is a `safeAreaInset`.
- Fixed sizes that fit the SE column (335 pt): challenge pod 280 pt (`Size.podCompact`), circle editor pod preview 220 pt, celebration stage 260 pt, progress rings 52–96 pt, the 64 pt emoji field (its neighbour is flexible), and icon columns of 22–28 pt.
- The circle pod (`onGeometryChange`, clamped to 160–360 pt) and the invite code (`minimumScaleFactor`) were already responsive.
- `ignoresSafeArea` is used only on the full-screen camera picker, which is correct. There are no `presentationDetents` in these areas, and no nested `ScrollView`s on the same axis (the other hits are previews or separate sheets).
- Text rows with `Spacer` and a trailing chip or button (leaderboards, invitations, members, calendar periods) compress or wrap their text. They do not overflow.

Verification (second commit, after review): the `LayoutOverflowTests` suite has 8 tests and all pass. `probeCatchesRigidChip`
shows the frame probe detects a chip drawing past the edge, so `placedChipsStayInside` would have failed with the old
`.fixedSize()` chips. The affected suites all pass: Focus timer, Challenge features, the group commitment suites, the
circle's home and the Component gallery. The full `swift test` ran 1,339 tests in 7 runs, and 1,338 passed. The one
failure is the known timing-flaky `LifetimePerformanceTests` "Frame cost…" test: the onboarding scene, not touched here,
under a load average of about 400–740. `make lint` reports 0 of 639 files needing formatting, and SwiftLint finds no
errors and no body-length findings in the files changed by this commit. Still open and not investigated here: the
"Invalid frame dimension" runtime warning noted under Phase 1. It was seen on Today, which another pass owns.

Not verified: simulator screenshots on an SE and a Pro Max, before and after (`docs/verification/stabilization/phase10/`).
They were skipped because the machine's load average stayed far above the limit of 100 (400–1000). The focus timer, the
celebration (pinned buttons) and the group-commitment action row are verified only by code review. Accessibility text sizes were reasoned
about, not rendered.

## Phase 12: Beli-inspired feature (planning only)
`docs/FUTURE_BELI_INSPIRED.md` covers the possible connections, three directions with none chosen, constraints, and
prerequisites. Nothing was built.

## Phase 8: editable Today

**What existed already:** Edit Dashboard was a native `List` sheet. It could add, remove (`onDelete`) and reorder
(`onMove`) the dashboard tiles, and reset them to the ones the person's goals suggest. The arrangement was saved per
account in `LocalDashboardStore` and wiped with the account. New accounts got tiles derived from their goals
(`DashboardPlanner.suggested`). Missing: reordering or hiding Today's other sections, putting goals first, a weight
tile, and a way back into the editor if the dashboard was hidden. Reset was saved at once instead of with Done.

**Changes (ADR 0037):**
- `DashboardConfiguration` gains `sectionOrder`, `hiddenSections` and `priorityGoals`. Its tolerant decoder loads
  arrangements saved by earlier versions (tiles only) as the default layout with their tiles intact. Unknown tiles,
  sections or goal ids are skipped, and a field of the wrong shape falls back to its default. `LocalDashboardStore`
  reads each account's entry on its own, so one unreadable entry doesn't drop the other accounts' layouts.
- The sections are `TodaySection`, in the order Today already had: today's commitments (can't be hidden), dashboard
  tiles, friends with similar goals, challenges with friends, circle progress, recent activity, the weekly recap,
  and the challenges the person joined. Milo, the focus timer, the week and the quick actions stay at the top.
- What waits on the person stays when its section is hidden: circle commitments, and challenge invitations waiting
  for an answer (Notifications doesn't list them). The "Weight history" link stays when the tiles are hidden.
- Today reads the stored layout before the goals and draws the sections only once the layout is known. A hidden
  section never flashes on launch and stays hidden if the goals can't be loaded. The layout, the tiles and the goals
  are applied together.
- The editor can't save before it has loaded: Done and Restore are disabled until then.
- Achievements and Milo aren't customizable components. Milo stays at the top and achievements stay on Profile. This
  is a deliberate scope decision.
- Edit Dashboard is still one `List` sheet. Its sections are: "Today, top to bottom" (drag, with a toggle per optional
  section), the tiles (drag or delete), "Add a tile", "Show these goals first" (toggles) and "Restore the default
  layout". Nothing is saved until Done. Changing sections alone doesn't freeze the tiles, which keep following the
  person's goals.
- The goals chosen in "Show these goals first" lead each group on Today. Counting doesn't change.
- `weightTrend` tile, opt-in only, never suggested. It shows the latest recorded weight in the person's unit and a
  neutral 30-day change, and opens the weight page.
- A quiet "Edit Today" link at the end of Today, so the editor is still reachable when the dashboard is hidden.
- The default order is exactly the old screen's, so anyone who never opens the editor sees no change.
- The empty Today has one way to start, not two. Milo's card no longer has its own "Create a goal" button
  (`today.empty.create`). It now says "Tap New goal and Milo will help you shape it", pointing at the "+ New goal"
  quick action, which is in the same place with or without goals and is the tutorial target. This is view-only, so
  there's no view-model test. `DashboardUITests`, `GoalEditorUITests` and `GymGoalSetupUITests` now tap
  `today.newGoal`.
- **Sync across devices: not supported.** No backend table holds dashboard or layout preferences, so it stays
  per-account on the device. No migration was added.

**Verification:**
- Package tests: `TodayLayoutTests` (core: default, reorder, hide, add/remove, priorities, encode round trip, old and
  newer shapes, a section never placed) and `EditTodayTests` (features: no customization required, a full edit kept
  across a relaunch through a fresh `LocalDashboardStore` over the same files, restore, weight tile, tiles saved
  without losing the layout).
- Review fixes, with tests: Done before the editor has loaded leaves the stored layout unchanged; hidden sections stay
  hidden when the goals can't be read; one unreadable account entry in `dashboards.json` keeps the other accounts'
  layouts (`LocalDashboardStoreTests`); goal ids or fields of the wrong shape are skipped; the default order is
  pinned. After Restore, the UI test waits for the water tile to go away instead of checking once.
- `DashboardUITests` gained hiding a section, a check after relaunch (scrolling to the tile, the SE fix) and restore.
  **Not verified on the simulator.** Under load averages of 450 to 640, both runs failed before reaching the dashboard
  steps: once at goal creation (the editor still open after Save), once at `today.summary` after onboarding.
  `testDeveloperPreviews…` failed in onboarding ("Failed to determine hittability"). A simctl screenshot of the default
  Today on "InIt Stabilize Max" is in `docs/verification/stabilization/phase8/`.
  The review fixes and the single-New-goal change came after those runs. The UI tests haven't been run again (load
  average around 700): **pending**. The screenshot predates the empty-state change and still shows "Create a goal".
- `MiloTests` "A proposal only becomes a goal when the user approves it, exactly once" failed on this branch's base
  (`bd73762`). It is fixed on `stabilize/core` in 74f9eb7, which runs the test on an empty account and adds a test for
  the similar-proposal path.

## Inventory for later phases (located, not yet reproduced)
- **Settings** is a block inside `ProfileView` (Appearance & theme, Health & location access, Friends, Appearance, Replay
  the tour, then Sign out / Delete account). There is no notification, privacy or support section yet (Phase 6.2). Done in
  Phase 6; see below.
- **Notifications:** only per-circle preferences exist; no global categories, no quiet hours. Local notifications are scheduled
  for reminders, Wrapped and focus (`InItTracking/Local*Scheduler`, `LocalFocusNotifier`). There is no completion notification
  (Phases 7.1 and 7.2).
- **HealthKit:** `HKObserverQuery` runs only in the foreground; `enableBackgroundDelivery` is not used (Phase 7.3). Queries
  are confined to `InItTracking` providers and are not issued from views.
- **Dashboard editing** already supports reorder, remove, add and reset, and persists per account (Phase 8, done: see above).
- **Profile photo and banner** use `PhotosPicker` and are only downscaled; there is no crop. A crop view exists for circles
  (`CircleCropView`) and can likely be reused (Phase 6.1). Done in Phase 6, reusing it; see below.
- ~~**Duplicate goals:**~~ done in Phase 4. Before: no check ran before creation. `GoalSuggestion.matches(goalTitle:)` and `GoalMatchingEngine` are
  reusable pieces (Phase 4).
- ~~**Objectives and supporting commitments:**~~ done in Phase 3.
- **Emoji in UI strings:** about 28 files match an emoji range scan; the list still has to be checked by eye (Phase 9).
- ~~**Possible overflow:**~~ done in Phase 10. The check-in sheet's seven duration chips now wrap.

## Dependencies between fixes
`TrackingPolicy` (1.4) is the base for: the health dashboard tile behavior (2.2), New Goal's "how should InIt track it" step
(5.2), the completion-notification event source (7.1), and duplicate detection by tracking source (4). Completion results
from `CommitmentService.log` (1.2) are the hook for the centralized completion event (7.1).

## Phase 9: emoji out of the interface, one icon registry

**Registry.** `InItDesignSystem/Icons/InItIcon.swift`: `InItIcon` names every app-level icon as an SF Symbol;
`InItSymbol` is the one way to draw a symbol (size from the type ramp via `Scale`, one semibold weight, hierarchical
rendering, colour from the theme via `Tone`, decorative unless labelled); `IconBadge(icon:)` puts a registered icon on the
pea-shaped ground. Domain types that already carried an SF Symbol name in `InItCore` (`GoalCategory`, `ChallengeKind`,
achievements, focus kinds, dashboard tiles) keep it, as the one source for that type, and are drawn through the same
components. Where a domain type had only an emoji, its icon is chosen once in `InItFeatures/Shared/DomainIcons.swift`.

**Audit** (Python scan of `Packages/InItKit/Sources`, `App/` and tests for U+1F000–1FAFF, U+2600–27BF, U+2B00–2BFF, U+FE0F):
45 non-comment emoji lines in app sources before, 5 after. `web/` and `supabase/` have none.

| Where | Before | Now |
|---|---|---|
| Circle activity reactions (`ReactionKind.emoji`) | 🎉 💚 🔥 👏 💪 on the reaction buttons | Registry symbols; the property is gone. Stored and sent by `rawValue`, unchanged |
| Challenges: card, detail banner, group row, share text | `Challenge.emoji` (default 🎯), editor field for an emoji | `Challenge.symbolName` (first category, else kind). Editor no longer asks. Share text has no emoji |
| Sponsored challenges (Explore rail, detail) | `SponsoredChallenge.emoji` (default 🏁, fixtures 📚 💻 🎓) | `SponsoredChallenge.symbolName` (its category) |
| Milo's scripted replies | 🌱 💚 🎉 at the ends of three lines | Removed; Milo's art and voice are unchanged |
| Milo's music flourish | ♪ ♫ as text | Registry symbols |
| Development reels (`SampleClips`) | 14 emoji drawn into the rendered videos | Registry symbols drawn with UIKit; cache folder versioned (`sample-clips-v2`) so old clips render again |
| Sample circles and challenges (fixtures) | Legacy `emoji:` arguments, never drawn | Removed |

**Chat reactions (follow-up).** The six built-in reactions are `MessageReactionChoice`. Each keeps the emoji it has always
been stored under (`key`, so old messages and other clients still match), but the picker and the chips on messages draw
its registry icon and read its name to VoiceOver ("On fire, 2"). A key the build doesn't know (an older build, another
client) is still shown exactly as stored. The picker is a system context menu, so its item glyphs are drawn by iOS at the
menu's own weight.

**Kept, on purpose.** Sample people's words in `DevelopmentFixtures` (a circle note, a message, two message reactions),
each line marked `// user-content`; the six stored reaction keys, marked `// stored-key`; ⚠️ in doc comments, never
drawn. **Phone country flags** (generated from the region code in `PhoneCountry.flag`, no symbol equivalent) stay as a
deliberate exception, pending the owner's approval.

**Stroke weight.** `IconBadge` draws through `InItSymbol` (`Scale.fixed`), so every interface symbol shares
`InItSymbol.weight` (semibold) and hierarchical rendering; badges were bold before.

**Data.** `Challenge.emoji` and `SponsoredChallenge.emoji` stay in the model (default `""`) so challenges saved by older
builds still decode; their value is ignored, as circles already ignore theirs. The server has no such column
(`group_challenges`, migration 0012), so nothing to migrate.

**Guard.** `InterfaceEmojiTests` scans every Swift, JSON, plist, strings and xcstrings file in the package's `Sources`
and in `App/`, for literal emoji, text-default emoji from U+2300 up (⏱), U+2B00–2BFF, and `\u{…}` escapes that produce
one. Swift comment lines are skipped; any other emoji line must end in `// user-content` or `// stored-key`, which covers
that line only. It also checks the display catalogs (interests, goal templates, achievements, circle achievements, reactions,
commitment kinds, challenge kinds). `IconRegistryTests` checks every registered name exists in the system symbol set.

**Not done.** About 190 `Image(systemName:)` call sites still name their symbol inline. They were not emoji and moving
them is a wide, UI-touching refactor; new code should use `InItIcon`/`InItSymbol`.

### Verification (Phase 9)
- `swift test`: 1,330 tests, 2 failures, neither from this phase. `MiloTests` "A proposal only becomes a goal when the user
  approves it, exactly once" fails the same way on bd73762 without these changes (the similar-goal check from Phases 3–4
  holds the proposal for review). `LifetimePerformanceTests` "Frame cost…" is the known load-sensitive timing test.
  The new `InterfaceEmojiTests` (4) and `IconRegistryTests` (2) pass.
- `make lint`: swiftformat clean; swiftlint at its known baseline.
- `make generate` and a Debug-Development build for the "InIt Stabilize" simulator: succeeded.
- UI: `ChallengeTimerUITests.testJoinSponsoredChallengeShowsDisclosureAndAddsPrivateGoal` passed.
  `ChallengeUITests.testJoinChallengeFromExploreAndSeeLeaderboard` reached the joined challenge, then failed at "joined
  challenges show on Today": the "Day One" achievement-unlock sheet still covered the screen. Main already has a UI-test
  fix that dismisses unlock celebrations (merge 30027c9); this branch predates it.
- Screenshots: `docs/verification/stabilization/phase9/` (Discover challenges, challenge detail, sponsored challenge
  detail, achievement unlock).
- Not seen on screen: circle activity reaction buttons, Milo's music flourish, rendered development reels.

### Verification (Phase 9 follow-up: chat reactions, badge weight, stricter guard)
- `swift test`: 1,331 tests, 2 failures, the same two as above (`MiloTests` approval, fixed on stabilize/core; the
  load-sensitive `LifetimePerformanceTests`). `InterfaceEmojiTests` (5) and `IconRegistryTests` (2) pass.
- Guard checked by mutation: a temporary `App/InIt/zz-probe.json` holding ⏱ and a `zz-probe.swift` holding
  `"\u{1F525}"` were both reported; the probes were deleted. JSON `\uXXXX` escapes are not decoded by the scan.
- `make lint`: swiftformat 0/641 files; swiftlint at its known baseline.
- App build for "InIt Stabilize" with these changes: succeeded (as part of the UI test run below).
- Chat reaction picker screenshot: **not taken.** A temporary UI test (not committed) was run twice under machine load;
  the first run's runner was terminated before the test began, the second lost its connection to the app after 22
  minutes. The picker and chips are unverified on screen.

## Phase 6: profile photo, banner and Settings

Branch `stabilize/settings` (worktree `~/dev/init-stab-settings`), cut from `stabilize/core` at bd73762. ADR 0036.

### Audit (what existed)
- **Profile editor** (`ProfileEditor.swift`): `PhotosPicker` buttons for photo and banner, `ImageDownscaler` only (no crop,
  no camera, no preview of the result). Each pick stored a new file through `MediaRepository`. Replaced or cancelled pictures
  were never deleted. Profile's own photo and banner could not be tapped.
- **Circles** (ADR 0014) already had a crop screen (`CircleCropView`), a camera (`CameraPicker`), and a pipeline that
  redraws the photo upright, drops all metadata and compresses (`CircleImagePipeline`), with tests.
- **Media** is device-local (`LocalMediaRepository`, absolute `file://` URLs). There is no storage bucket for profile media,
  only `circle-avatars`. With profile sync on, `save_own_profile` writes `avatar_url`/`banner_url` as given, so a device
  file URL reaches the server, and other people can't load it.
- **Earned frames and banners** (ADR 0020/0024): an equipped banner reward is drawn over the photo banner. This was kept.
- **Settings** was a block of rows in `ProfileView`. Existing pieces that work: tracking settings (Apple Health, sources,
  sync, gym places), activity log, meals and water, dashboard editor, theme (in the profile editor), light/dark
  (`AppearancePreference`), Milo visibility toggle, per-achievement visibility, per-circle activity preferences, per-goal
  reminders and `ReminderScheduling.authorization()`, `BlockRepository` (unblock only from a circle's member list), the
  tour replay, sign out, account deletion, `BuildInfo` version.

### What changed
| # | Before | Now | Status |
|---|--------|-----|--------|
| 6.1a | Own photo/banner not tappable on Profile | Tapping either opens: Choose from library, Take photo (where a camera exists), Remove. Then a crop screen (drag, pinch or slider zoom, live preview), then Save. The change is saved at once through the session. | Fixed |
| 6.1b | No crop | `PhotoCrop` (any aspect). `CircleCrop` delegates to its square case; circle output is unchanged. | Fixed |
| 6.1c | Banner downscaled to any shape | Banner is cropped 5 : 2 and stored at 1500 x 600; photo at 512 x 512. JPEG, quality lowered in steps toward a 500 / 300 KB target (a target, not a cap; the hard cap is `MediaKind.maxBytes`, 8 MB). Redrawn upright with no metadata (circle pipeline's render step). | Fixed |
| 6.1d | Replaced and cancelled pictures left on disk | A replaced file is deleted after the profile is saved. A failed save deletes the new file and keeps the old one. Cancelling the editor deletes what it stored. Swipe-to-dismiss is blocked while a new picture is unsaved. | Fixed |
| 6.1e | Stored file URLs break if iOS moves the app container | `MediaLocation.rebased` points them back into the media folder when profiles are read from the local store | Fixed (local store) |
| 6.1f | Unloadable avatar showed a broken-image glyph | `Avatar` falls back to initials | Fixed |
| 6.1g | Nothing stopped editing another profile in the app layer | `ProfileMediaService` and `ProfileEditorViewModel` refuse any profile that isn't the signed-in person's (the server already refuses) | Fixed |
| 6.2 | Settings mixed into Profile | `SettingsView`: a native `Form` with six sections, reached from the gear on Profile or the Settings row. Profile keeps Friends and the Settings row. | Done |

### Settings map (row → what it does)
- **Account:** Name, username and bio → profile editor. Profile photo → the photo flow above. Frames and banners → earned
  rewards (wear or take off). Signed in as → the session's email. Sign out → `SessionController.signOut`. Delete account →
  the existing confirmation sheet.
- **Health and Tracking:** Apple Health, sources and location → `TrackingSettingsView`. Activity log and history →
  `ActivityLogView`. Meals and water → `NutritionView`.
- **Notifications** (only where reminders can be delivered): Notifications in iOS Settings → shows the authorization and
  opens iOS's notification settings for InIt. Goal reminders → goals with reminders and their times; each opens the goal.
  Circle activity (only with circles) → each circle's `CircleNotificationSettingsView`. This is in-app prominence, not push.
- **Appearance:** Theme → saved on the profile through the session. Light or dark → `AppearancePreference`. Today dashboard
  → `EditDashboardView`.
- **Privacy:** Show my Milo to others → `showsMiloToOthers`. Who sees my achievements → `AchievementsView` (visibility per
  achievement). Blocked people (new list over `BlockRepository`) → lists only blocks you made, and unblocks.
- **Support:** Help → the help page in an in-app Safari view. Report a problem → Mail, prefilled; `mailto:` when
  Mail can't compose. Both are shown only when set in build configuration. Replay the tour. Version → `BuildInfo`
  version (build).

### Gaps (left out on purpose: no implementation to wire)
- **Account:** changing email or password, linked sign-in methods.
- **Notifications** (for Phase 7 and the notification-system branch, ADR 0034): goal completion, challenges, friends, Milo
  encouragement, and quiet hours. There are no global categories. Completion announcements exist only as the
  `ReminderScheduling.announce` hook, with no preference.
- **Appearance:** in-app accessibility, haptics and motion preferences. Motion follows iOS Reduce Motion; haptics have no
  switch.
- **Privacy:** profile visibility (the server decides who sees `public_profiles`; no setting), a default goal visibility
  (it is per goal; goals start private), data export, and clearing this device's data without signing out.
- **Support:** Help and Report a problem are built (fifth commit) but stay hidden until the owner provides
  `INIT_SUPPORT_URL` (an https page) and `INIT_SUPPORT_EMAIL`. **The owner must provide these values.** Feedback is
  still not built.
- ~~**Profile media on the server**~~ (closed in the fourth commit, see "Profile pictures other people can see" below).
  It goes live only once 0034 is deployed and `SUPABASE_PROFILE_MEDIA = YES` is set.
- ~~**Blocked people in sync mode**~~ (closed in the third commit, see "Blocked people's names" below): a person you
  blocked was listed as "Someone you blocked" because a blocked profile can no longer be read.
- **Developer info** stays on Profile (development builds only).

### Moved controls and UI tests
Sign out, Delete account, Replay the tour and the activity log moved into Settings, and keep their accessibility
identifiers. `UITestSupport.openSettings` was added, and the 8 call sites in 5 UI test files now open Settings first.
`SettingsUITests` is new.

### Also fixed
- The default (pattern) profile banner was seeded with `String.hashValue`, which Swift randomises per launch, so it
  changed colour every time the app started. Profile, the profile editor and Frames & banners now use
  `Banner.seed(for:)`, which is stable.

### Review fixes (second commit)
- **Orphaned pictures:** in the profile editor, a picture that is picked and then removed or replaced before Save is
  deleted when the save succeeds. Only pictures still on the saved profile are kept.
- **Camera → crop:** the captured photo is held (`ProfilePhotoEditor.pendingCapture`) until the camera's full-screen
  cover has closed. The crop sheet then opens from the cover's `onDismiss`. Before, the sheet was presented while the
  cover was still closing, and SwiftUI usually dropped it.
- **Local paths never reach the server:**
  - `ShareableLookProfileRepository` sends a picture only if it is an https URL, and otherwise sends no picture.
  - It keeps the owner's choice in a device copy (`profile-pictures-<id>`). The copy is excluded from backup, wiped on
    account deletion and listed in `LocalDataRegistry`.
  - The copy is shown while the server holds no picture; a picture set on another device wins. It is rebased with
    `MediaLocation.rebased`.
  - `SupabaseProfileRepository.update` also never sends a non-https URL: it keeps the https picture it last read, or
    sends none. A removal is still sent.
  - No migration. ADR 0036 records the bucket and the https check that showing pictures to others needs.
- **Replay the tour** from Settings first closes Settings, then starts the tour from Profile, so the tour's anchors are
  on screen.
- **Stale errors** are cleared by `cancelCrop()` and at the start of `storePrepared` and `commit`.
- **Settings photo changes** are applied even if Settings is released mid-save. The service and owner are captured
  strongly, so a failed save still removes the new file.
- **Media deletion** removes only a file directly in the media folder (after resolving `..` and `.`). `rebased` leaves
  alone any URL with `..`, `.` or empty components.
- **Design tokens:**
  - crop window sizes, inset and previews → `Size.crop*`;
  - dim and outline colours and the zoom step → `Overlay.crop*`;
  - the camera's capture quality is a named constant;
  - the settings chevrons use `Typography.footnoteStrong` and are hidden from VoiceOver.
- **Docs:** ADR 0036 now calls the 300/500 KB sizes a target, with the hard cap `maxBytes`.
- **Tests:** `UITestSupport.openSettings` was moved, so `tab()` keeps its doc comment.
- **Known side effects:**
  - Existing people's default (pattern) banners change colour once, because the seed is now stable.
  - A crash between storing a picture and saving the profile can leave an orphaned file in the media folder. Nothing
    sweeps that folder yet.
- **Verification (second commit):**
  - The affected suites passed: `ProfileMediaTests`, `PhotoCropTests`, `ShareableLookTests`, `LocalMediaDeletionTests`,
    `ProfilePictureUploadGuardTests`, `SettingsTests`, `BannerSeedTests`, `LocalAccountWipeTests`, the registry and
    account-deletion suites, and `CircleIdentity`: 81 tests, 0 failures.
  - Full `swift test`: 1,356 tests, 1 failure. It is `MiloTests` "approves exactly once", which fails on the base and is
    fixed on stabilize/core.
  - `make lint`: 0/650 files need formatting. swiftlint reports only its existing baseline; the errors it reports in
    the changed files (`AppContainer` length and parameter count, `SupabaseProfileRepository` coding keys) were already
    there.
  - iOS: `make generate`, then `xcodebuild build-for-testing` (InIt-Development, Debug-Development,
    `generic/platform=iOS Simulator`): TEST BUILD SUCCEEDED. The first attempt caught a `Self.captureQuality` scope
    error in the camera coordinator, which is fixed.
  - No simulator was run: the old one is gone, and the load average was above 600.

### Blocked people's names (third commit, approved by the product owner)
- **Migration `supabase/migrations/0033_blocked_people_names.sql`:**
  - adds `public.my_blocked_people()`, a `security definer`, `stable` function with an empty `search_path` (the
    convention in 0004/0005) and fully qualified names;
  - returns `(blocked_id, handle, display_name, blocked_at)` only for `user_blocks` rows where `blocker_id = auth.uid()`;
  - returns no rows without a signed-in caller;
  - never shows avatar, bio, goals or who blocked the caller;
  - execute is revoked from `public` and `anon` and granted to `authenticated`;
  - no table or policy changes.
- **App:**
  - `BlockRepository.blockedPeople(by:)` returns `BlockedPerson` (id, handle, display name, blocked at).
  - Supabase calls the RPC and adds blocks made on this device that aren't on the server yet. If the function isn't
    deployed, it falls back to the old id-only list.
  - In-memory names rows from an optional profile store and records the time of each block.
  - Local returns ids, and the screen names them from the app's profiles; without sync, every profile is still
    readable.
  - `BlockedPeopleView` shows names and handles in sync mode. It shows "Someone you blocked" only for a row with no
    name and no readable profile.
- **Tests:**
  - `BlockedPeopleNamesTests` (3): the fixture, names while profiles are hidden, unblock, other people's blocks, and
    the fallback;
  - `BlockedPeopleRPCTests` (decoding the RPC shape);
  - `BlockedPeopleContractTests` (the migration text);
  - `supabase/tests/blocked_people_names.sql`.
- **SQL test run:** done in a throwaway local container (`ghcr.io/supabase/postgres:17.12.0.002`, removed afterwards).
  - The bare image lacks GoTrue/storage pieces (`auth.users.email_confirmed_at` and others, `storage.buckets`,
    `storage.objects`, `storage.foldername`). A test-only shim, not committed, added them.
  - Migrations 0001–0030 and 0033 then applied with `ON_ERROR_STOP`, one transaction per file.
  - `blocked_people_names.sql`, `blocked_relationship_visibility.sql` and `profile_sync.sql` passed (psql exit 0).
  - A deliberately leaky version of the function (one that also lists who blocked the caller) made
    `blocked_people_names.sql` fail.
- **Not applied anywhere.** No hosted or shared project was touched. Deploying 0033 needs approval.
- **Package results:**
  - Affected suites (`BlockedPeople*`, `SettingsTests`, `SupabaseSchemaContract`, the registry, the account wipe,
    RPC encoding, block suites): 62 tests, 0 failures.
  - Full `swift test`: 1,361 tests, 2 failures. Both were already known: `MiloTests` "approves exactly once" (base;
    fixed on stabilize/core) and `LifetimePerformanceTests` "Frame cost…" (timing under load).
  - `make lint`: 0/652 files need formatting.

### Profile pictures other people can see (fourth commit, approved by the product owner)
- **Server: migration 0034.**
  - A private `profile-media` bucket: JPEG only, 8 MB, objects at `<owner uuid>/(avatar|banner)-<random>.jpg`.
  - Owner-only insert, update and delete in their own folder. Signed-in people can read, except across a block in
    either direction (same rule as `public_profiles`).
  - `save_own_profile` saves only an https URL in the caller's own folder; anything else becomes no picture.
  - Table constraints accept only null or https URLs.
  - Device paths already saved on profiles are cleared.
- **Client.**
  - `ProfileMediaUploading` (InItCore) and `ProfileMediaPath` (the object and URL rules). In-memory
    `InMemoryProfileMediaStore` (InItFixtures). `SupabaseProfileMediaStore` uses supabase-swift Storage, already a
    dependency, so nothing new was added.
  - Wired in `AppContainer` only when profile sync is on and `SUPABASE_PROFILE_MEDIA = YES`. The new key goes through
    `Shared.xcconfig`, `project.yml`, `Info.plist` and `ConfigurationKey`, and defaults to NO.
  - `ProfileMediaService` and the profile editor upload first, then save the https URL. The device file is kept as a
    cache, mapped in `profile-media-copies` (excluded from backup, wiped on deletion).
  - A failed upload or save leaves the old picture. The replaced object is removed only after a successful save.
  - `PictureURLResolver` (design system, set in `RootTabView`) shows stored pictures through the device copy or a
    signed link in `Avatar` and `RemoteImage`.
  - Local-only mode is unchanged.
- **Tests:**
  - `ProfileMediaUploadTests` (8): upload-then-save ordering, a failed upload, a failed save, owner-only paths,
    another person's folder refused, the path shape, local-only unchanged, editor upload and failure, and display
    across a block.
  - `ProfileMediaContractTests` (2).
  - `supabase/tests/profile_media.sql`, which covers the bucket, name rules, owner-only writes, reads across a block,
    the `save_own_profile` https and own-folder check, and the table constraint.
- **SQL run:** in a throwaway local container with the shim described above (plus storage grants), every migration
  0001–0034 applied.
  - Passed (psql exit 0): `profile_media.sql`, `blocked_people_names.sql`, `profile_sync.sql`,
    `blocked_relationship_visibility.sql`.
  - `circle_identity.sql` fails in this shim environment ("owner uploads a picture") with and without 0034, so it is
    the shim (no real Storage service), not this change.
- **Limits:**
  - A signed link someone already has keeps working until it expires (6 hours), even after a block.
  - Nothing sweeps objects left behind by a crash between upload and save.
  - Not tested against a real Storage service: no hosted or shared project was used.
- **Package results:**
  - Affected suites (profile media and upload tests, ShareableLook, PhotoCrop, Settings, BlockedPeople, the
    registry, the account wipe, AppContainer, ConfigurationLoader, the schema contract, BannerSeed): 120 tests,
    1 failure. The failure was a double delete in the failed-save path, which I fixed; then `ProfileMediaTests` and
    `ProfileMediaUploadTests` passed (21 tests).
  - Full `swift test`: 1,371 tests, 1 failure (`MiloTests` "approves exactly once", from the base).
  - `make lint`: 0/658 files need formatting.
  - iOS `build-for-testing` (generic simulator): TEST BUILD SUCCEEDED.

### Help and Report a problem (fifth commit, approved by the product owner)
- **Configuration:**
  - `INIT_SUPPORT_URL` and `INIT_SUPPORT_EMAIL` are new non-secret keys in `Config/Shared.xcconfig`, empty by
    default. In an xcconfig, `//` starts a comment, so a URL is written `https:/$()/…`.
  - They reach the app through `project.yml` (Info.plist keys `InItSupportURL` / `InItSupportEmail`), `ConfigurationKey`
    and `AppConfiguration.support` (`SupportConfiguration`), then `BuildInfo.supportURL` / `supportEmail`.
  - A non-https URL, or an address that doesn't look like one, counts as not set.
- **Settings › Support:**
  - Help opens the page in `SFSafariViewController`.
  - Report a problem opens `MFMailComposeViewController` to that address. The subject is "InIt problem report". The
    body has only the app version, build, iOS version and device model: no name, email, account id, logs, goals,
    Health or location data.
  - Without Mail, the same report opens as a `mailto:` link.
  - Each row is hidden while its value is empty, so there is no placeholder.
- **The owner must provide both values.** Until then, neither row appears.
- **Tests:**
  - `SupportRowsTests` (3): hidden when unset, each shown when set (and in order), and the report body limited to
    the four fields, also as a `mailto:` link;
  - `ConfigurationLoaderTests` "Support values…" (empty, https only, address shape);
  - `SettingsTests` now includes both rows in its "everything" layout.
- **Results:**
  - Affected suites (`SupportRowsTests`, `SettingsTests`, `ConfigurationLoaderTests`, `AppContainerTests`,
    `BlockedPeople*`): 39 tests, 0 failures.
  - Full `swift test`: 1,375 tests, 2 failures, both already known: `MiloTests` (base) and `LifetimePerformanceTests`
    "Frame cost…" (timing under load).
  - `make lint`: 0/661 files need formatting.
  - iOS `build-for-testing` (generic simulator): TEST BUILD SUCCEEDED. The first build flagged a Swift 6 isolation
    warning in the Mail delegate; the fix (`MainActor.assumeIsolated`) builds without warnings in that file.
  - Not run on a simulator or device: the Safari and Mail sheets were built but not opened.

### Security review of 0033 and 0034 (sixth commit; both migrations amended in place, never applied)
- **0034, pictures are own-folder paths.** `avatar_url` / `banner_url` hold an object path, checked by the table
  (`is_profile_media_path`: the row's own folder, the right kind). Column INSERT/UPDATE is revoked from `authenticated`;
  the only writer is `set_own_profile_picture(kind, object_path)`, which changes one column. `save_own_profile` no
  longer writes pictures. This closes: a direct PATCH; an attacker host or `project@attacker` host; a victim's object.
  Every non-conforming stored value is cleared.
- **0034, reads.** The owner reads their folder; others read only a *current* picture (definer yes/no check), never
  across a block. No UPDATE policy, so nothing moves into or out of the bucket. Account deletion queues
  `('profile-media', '<id>/')` in 0025's cleanup queue.
- **0033, rename watching.** `user_blocks` gets a handle/display-name snapshot from a BEFORE INSERT trigger (client
  values ignored; empty when the other person had already blocked the caller). `my_blocked_people()` returns it.
- **Client.** Pictures are written by `ProfileRepository.setPicture` (one picture; the session's copy updates). Reads
  turn a stored path into a URL on the app's own configured project. With media on, `displayURL` returns nil for any
  https URL it doesn't manage. Signed links last 15 minutes (refreshed 2 minutes early); uploads use
  `cacheControl` 900. A storage removal is tried twice and then logged without PII. After an apparent save failure the
  profile is read again and an object it points to is never deleted. `SUPABASE_PROFILE_MEDIA` turns on only for an
  https project URL with an empty path.
- **SQL (throwaway container `ghcr.io/supabase/postgres:17.12.0.002` + shim, removed afterwards; migrations
  0001–0034, one transaction each):** `profile_media`, `blocked_people_names`, `profile_sync`,
  `blocked_relationship_visibility`, `profile_cosmetics`, `account_deletion` all psql exit 0. New SQL checks: attacker
  host, userinfo host, a victim's path, wrong kind, a direct PATCH (insufficient_privilege), a replaced object
  unreadable, listing shows only current pictures, an orphan unreadable, no move/rename by UPDATE, deletion queues the
  folder, a rename after a block not shown, blocking back reveals nothing. Mutation checks (re-granting the column,
  loosening the read policy, loosening the RPC, removing the snapshot) each made the tests fail.

### Migrations (Phase 6)
| Migration | What | Status |
|-----------|------|--------|
| `0033_blocked_people_names.sql` | `my_blocked_people()`: the caller's own blocks with the handle and display name snapshotted on `user_blocks` at block time (a later rename is not shown; empty if the other person had already blocked the caller) | Written and tested in a throwaway local container. **Not applied to any hosted or shared database; deploy needs approval.** |
| `0034_profile_media.sql` | Private `profile-media` bucket (JPEG, 8 MB; owner-folder insert/delete, no UPDATE policy; others read only current pictures, never across a block). `avatar_url` / `banner_url` hold own-folder object paths (table CHECK), written only by `set_own_profile_picture` (column privileges revoked; `save_own_profile` no longer writes pictures). Clears every other stored value. Queues a deleted account's folder for Storage cleanup | Written and tested in a throwaway local container. **Not applied to any hosted or shared database; deploy needs approval; then set `SUPABASE_PROFILE_MEDIA = YES`.** |

### Verification (Phase 6)
- **Package tests** (`swift test`, final sources): 1,347 tests, 1,345 passed, 2 failed (both explained below). New suites: `PhotoCropTests` (8),
  `ProfileMediaTests` (9), `SettingsTests` (5), `BannerSeedTests` (1). They cover crop math, clamping and shape, the square
  case matching `CircleCrop`, formats, URL rebasing, save/replace/remove/restore, a failed save keeping the old picture,
  retry after a storage failure, refusal on someone else's profile, editor staging and cancel, the settings row map and
  hiding, theme and Milo persistence, and the blocked list.
- **Failures not caused by this phase:**
  - `MiloTests` "A proposal only becomes a goal when the user approves it, exactly once" fails deterministically. The
    similar-goal check from Phases 3-4 (bd73762) sends the reading proposal to review, because the fixtures already
    hold a reading goal. Phase 6 doesn't touch Milo, goals or similarity.
  - `LifetimePerformanceTests` "Frame cost..." (known: it fails under load).
  - `OnboardingEndingClockTests` "A relaunch resumes..." failed once under load (wall clock) and passed alone.
- **iOS build:** `make generate`, then `xcodebuild` `InIt-Development` Debug-Development for the simulator: BUILD SUCCEEDED.
  The final sources were built with build-for-testing against `generic/platform=iOS Simulator`.
- **Lint:** `make lint`: swiftformat 0 files to format. The swiftlint baseline is reported but doesn't fail; no new
  swiftlint errors in the changed files.
- **Simulator (InIt Stabilize SE):** `SettingsUITests` (new) ran 4 times; it onboarded and reached Profile each time.
  - The photo menu and banner menu were seen working. Tapping the photo opens "Profile photo" with Choose from library
    and Take photo (no Remove while there is no photo). Tapping the banner opens "Profile banner".
  - Run 1 failed on a "Cancel" button that iOS 26's floating menu doesn't have (fixed: tap outside).
  - Run 3 failed on a duplicate "Choose from library" match (fixed: `firstMatch`).
  - Run 4 timed out waiting for the photo picker grid. The query matched a Profile image instead of a picker cell, and
    the runner restarted.
  - Run 5's runner was terminated before connecting. Afterwards the simulator no longer existed (`simctl list` doesn't
    show AB2D7C8A-...): it was removed outside this session. No other simulator was used.
  - The screenshots from runs 1 and 4 were deleted when the folder was cleared for a rerun, and could not be retaken.
    `docs/verification/stabilization/phase6/` therefore holds no screenshots.
- **Not verified:**
  - Picking a real photo through the picker, the crop screen on device, Save and Remove end to end in the app.
  - The camera.
  - The Settings screen rendering (it was never reached on the simulator).
  - The updated sign-out, delete, tour and activity-log UI tests (not run).
  - The photosPicker opening from the confirmation dialog's action.
  - A real Supabase upload or sync of pictures. None exists; see the gaps.
  - Two accounts (that nobody else can edit) beyond the unit tests and the existing server function.

## Phase 13: test gaps closed (branch `stabilize/release-checks`)

Tests added for the requirements a coverage audit found tested only weakly. Only tests and test tooling changed; no
production code changed.

### Req 12: weight setup only when relevant
`Packages/InItKit/Tests/InItFeaturesTests/WeightSetupRelevanceTests.swift` (suite "Req 12: weight setup only when relevant").
The New Goal form shows `WeightSetupFields` exactly when `healthKind?.weightDirection` is set (GoalEditorView), so the
tests check that value and what saving writes.
- Typing "Lose weight" recognises the outcome and offers the weight setup without applying it; taking it sets
  `healthKind == .loseWeight`, direction `.lose`, and keeps the outcome.
- Picking "Lose weight" saves a goal with `healthKind == .loseWeight`, a `WeightPlan` (direction, start and goal weight) and
  the current weight.
- Gain and maintain weight get their own directions; only those three kinds, and only the lose and gain outcomes, lead to
  weight questions.
- A reading goal and a steps goal never get weight fields; the steps goal saves no plan and no measurement.
- Leaving the weight setup clears the answers.
- Onboarding asks no weight questions: "I want to lose weight" offers the weight commitment first, and confirming it plants
  a plain goal (no `healthKind`), with no plan and no health profile. Weight setup is left for New Goal.

### Req 16: Settings rows do what they say
`Packages/InItKit/Tests/InItFeaturesTests/SettingsActionsTests.swift` (suite "Req 16: Settings rows perform their actions"),
next to the existing `SettingsTests` (row map, hiding) and `SupportRowsTests` (Help, Report a problem).
- Theme: saved on the latest stored profile without undoing a change made elsewhere; a failed save shows the error and
  keeps the saved theme.
- Show my Milo: off and on, each saved.
- Blocked people: the screen Settings opens lists this account's blocks; unblocking removes one only.
- Sign out: the session ends and only the Health and location wipers run (goals and account data stay).
- Delete account: the sheet Settings builds is armed only by the loaded username and deletes through the session (both
  wipes run, the session ends).
- Notification permission: each iOS answer is read and worded ("Allowed", "Off in iOS Settings", "Not asked yet", "Not
  available").
- Goal reminders: exactly the active goals with reminders, with their times (not silent, unscheduled, archived or
  someone else's goals).
- Circle activity: hidden with no circle, shown with one; the screen it opens saves the circle's preference.
- Milo & AI: shown only where Milo runs; the screen's model turns AI on and off, saved per person.
- Send feedback: shown only with both the feedback service and diagnostics.
- Pure navigation (Today dashboard, frames and banners, achievements, Health, activity log, meals): views build their models
  from Settings' own dependencies; the dashboard editor is checked to open on this account's saved arrangement. The others
  are only `NavigationLink`s and sheets with nothing to assert without UI; their own suites test those screens.
- The colour scheme row (light, dark, system) is `@AppStorage`; `AppearancePreferenceTests` covers the preference.
  Replay tour and version are display or tutorial hooks; not tested here.

### Req 20: data survives migrations and app updates
- **Server.** `scripts/db-upgrade-test.sh <container> [cutoff]` with `supabase/tests/upgrade/seed_0030.sql` and
  `supabase/tests/upgrade/verify_upgraded.sql`. It resets a disposable database like `db-test.sh`, applies 0001-0030,
  commits realistic rows (five accounts; avatars as an old device path, an https URL, an own-folder path and another
  person's path; friendships; blocks including a mutual block and blocks across friendships; a circle with an owner-written
  admin row; shared, private and archived goals; manual, Health and place check-ins; period completions; discovery
  settings), then applies 0031-0045 in filename order and checks: every row kept; 0033 block snapshots backfilled (empty
  for the mutual block); 0034 keeps only own-folder pictures; 0035 ends exactly the friendships a block spans; 0042 leaves
  existing memberships alone and hides Health and place check-ins from a circle-mate while the owner reads all; what each
  person reads through `list_friend_connections` and `my_blocked_people`; and that the new rules apply to the old rows.
  The storage stand-ins are inline in the script, like `db-test.sh`'s auth stand-ins (the bare image has an empty
  `storage` schema). The upgrade files live in a subfolder so `db-test-stack.sh` (which runs `supabase/tests/*.sql`) does
  not pick them up.
- **App.** `Packages/InItKit/Tests/InItPersistenceTests/LegacyStoreUpgradeTests.swift`. The files are the real output of
  the shipped builds: `release/accountability-rc1` (02078bd) and `release/alpha-1` (30027c9) InItCore and InItPersistence,
  taken with `git archive`, built in a scratch package, writing through their own `LocalGoalRepository`,
  `LocalProfileRepository` and `LocalDashboardStore`. The current build reads every goal field (schedule, reminders, time
  zone, archived goal), every check-in (sources, evidence, note), the profile (Milo look, Milo visibility, interests; the
  photo URL from the old container is pointed into the new media folder) and the arranged dashboard (with today's
  sections in default order). Nothing is quarantined, and the first save rewrites the store without loss.

### Req 22: Reduce Motion and accessibility labels
- `Packages/InItKit/Tests/InItDesignSystemTests/ReduceMotionTests.swift` (suite "Req 22: Reduce Motion"):
  `reducedMotionEnabled` follows the system setting alone (`_accessibilityReduceMotion`, the writable side of
  `accessibilityReduceMotion`); the developer toggle works in debug builds only; every shared animation token is off under
  Reduce Motion. Rendered with ImageRenderer (as the other design-system tests do), with the system setting on: confetti is
  drawn already scattered and stays the same picture (without it, the first frame has every piece at the centre); an epic
  badge's shimmer band rests as on a still badge.
- `App/InItUITests/AccessibilityLabelsUITests.swift`: Today (notifications, Milo, New goal, check-in buttons), New Goal
  (area, cancel, save) and a friend's profile (picture, block, message) have spoken labels.

### Still unverified
- `AccessibilityLabelsUITests` compiles (iOS build-for-testing) but was **not run**: machine load stayed far above the
  agreed ~150 ceiling (readings 220-880) for the whole session. Until it runs, the labels on Today, New Goal and the
  friend profile are checked only by reading the source.
- The macOS accessibility tree is empty for SwiftUI views in package tests, so labels cannot be checked at unit level.
- `MiloFlourish`'s keyframe paths under Reduce Motion: ImageRenderer draws no music notes either way, so the reduced
  path is not told apart by pixels. The `.confetti` flourish uses `ConfettiBurst`, which is covered.
- Celebration screens (`CircleCreatedCelebration`, `FocusCompletionView`) are not rendered under Reduce Motion; they use the
  shared `Motion` tokens, which are.
- The SQL upgrade test runs against the bare Supabase Postgres image with auth and storage stand-ins, not a full
  Supabase stack or a copy of hosted data; it was run by hand (`scripts/db-upgrade-test.sh <container>`), not in CI.
- The legacy local stores cover rc1 and alpha-1. Older internal builds
  are not covered.
- Settings rows that only navigate (frames and banners, achievements, Health, activity log, meals), replay tour, and
  the colour-scheme row's UI are not driven end to end.

### How it was verified
- New suites: `scripts/package-test.sh test --filter "WeightSetupRelevanceTests|SettingsActionsTests|LegacyStoreUpgradeTests|ReduceMotionTests"`:
  32 tests (8 + 12 + 4 + 4), all pass.
- Full package: `scripts/package-test.sh test`, rc 0: 61 + 58 + 557 + 93 + 824 + 16 + 18 tests, none failing.
- `make lint`: SwiftFormat 0/747 files need formatting. SwiftLint flags `LegacyStoreUpgradeTests` (line length and type
  body length in the verbatim JSON); like the rest of the known baseline, it does not fail `make lint`.
- `make generate`, then `xcodebuild build-for-testing -scheme InIt-Development -configuration Debug-Development
  -destination 'generic/platform=iOS Simulator'`: `** TEST BUILD SUCCEEDED **` (the new UI test compiles).
- SQL: `scripts/db-upgrade-test.sh <throwaway container of ghcr.io/supabase/postgres:17.12.0.002>`, rc 0 in about 9 s,
  `NOTICE:  upgrade_0030_to_latest: all checks passed`.
- Mutations, each restored afterwards; every one failed at least one new test:
  - SQL: remove the 0033 backfill; remove the 0035 friendship cleanup; delete place check-ins in 0042; clear every
    avatar in 0034; let circle-mates read every check-in in 0042.
  - Swift: every health kind gets a weight direction; the lose-weight outcome loses its health kind; reminders list
    archived goals (this one first survived, because the in-memory repository already drops archived goals, so the
    test now uses one that returns them); sign-out runs the deletion wipe; feedback shows with either service; the theme
    is saved on the stale in-memory profile; "denied" reads as "Allowed"; the profile photo is not rebased; a missing
    `matchingConsent` fails decoding; `reducedMotionEnabled` ignores the system setting; confetti ignores Reduce Motion;
    the badge shimmer ignores Reduce Motion.

## Phase 5: simplify the native iOS experience

Branch `stabilize/native` (worktree `~/dev/init-stab-native`), cut from `main` at 0e343d0. No ADR: nothing here is an
architectural decision. Screenshots (before/after, iPhone 17 simulator "InIt Native P5", iOS 27.2) are outside the repo, in
`/private/tmp/claude-501/s/473652158703/scratchpad/phase5/{before,after}/`; the before set was built from an untouched
`git archive` of 0e343d0.

### Audit (5.1 and 5.3)

| Screen | Controls found | Duplicate or excess | Decision |
|---|---|---|---|
| New Goal | Name, Area menu, Health templates menu, two capsule pickers (rhythm, measure), amount + unit, Apple Health row, More options, pinned Create | Step 3 ("how InIt tracks it") was only visible for Apple Health readings; the focus timer sat behind More options. The system keyboard toolbar's floating Done was drawn over the right end of Create goal. With Milo's suggestions up, the templates row and a long footer pushed More options off screen | Fixed (see below). Capsule pickers kept: they are segmented controls with per-segment identifiers the UI tests use, and already wrap at accessibility sizes |
| Today | One New goal, one Check in, Edit Today, week strip, summary | None left after Phases 8 and 10 (the weight link next to a weight tile is two ways to one page, but the link exists for when the tile is hidden) | Left as is |
| Explore / Discover | Search field, then a horizontal rail of "All" + one chip per area | The rail is a filter that takes a full row and scrolls sideways | One filter menu (native `Menu` + `Picker`) beside the search field; the button shows the chosen area |
| Circles tab | My Circles / Recommended / Discover chips | Acts as a segmented control | Left as is: a native segmented picker can't keep the per-segment identifiers five UI-test files use |
| Circle detail | Tab bar (4), manage menu, inline New challenge | New challenge and Share invite are in the manage menu and inline | Left as is: the inline copies are the contextual ones (under Challenges, on the invite card); the custom tab bar shows an attention dot a native picker can't |
| Goal detail | Check in, Edit (inline) or Timer, ••• menu with Edit and Archive | Inline Edit repeated the menu's Edit goal | Inline Edit removed; a timed goal keeps Timer beside Check in |
| Challenge detail | Join or Leave, inline Share, ••• menu with Share | Share twice | Left as is: inline Share is a small icon and Leave doubles as the "joined" state the UI tests read |
| Milo | Challenge idea card with Create, Customize, Suggest another, Save for later | Create and Customize opened the same editor; four buttons on two rows | One "Review and create" button and one ••• menu for Suggest another and Save for later |
| Milo | Goal proposal (Add, Edit, Not quite), toolbar wardrobe + grid tile, AI settings + AI card | Wardrobe and AI settings reachable twice | Left as is: three UI-test files use each copy, and the AI card shows only while AI is off |
| Profile | Your clips and Saved clips side by side, Settings gear and Settings row | Two clip buttons; Settings twice | Clips became one menu. The Settings row was left (Phase 6 placed it; changing it is that phase's call) |
| Settings | Native list, pickers, toggles | None | Left as is |
| Check-in sheet | Seven duration chips beside a stepper | Two ways to set one value | Left as is: the chips are the one-tap path (Phase 10 made them wrap) |

### What changed
- **New Goal, step 3 always says how it's tracked.** `TrackingSuggestion` (InItCore, pure) infers it: a Health reading
  suggests Apple Health (switched on by itself only when Health is already connected, offered otherwise, as before),
  focused time ("Study 45 minutes", "Deep work 2 hours") suggests the focus timer, and everything else, reading included,
  is checked in by hand. When Apple Health has nothing for the goal but another source fits, the form shows one native
  menu row, "Tracked by: Focus timer / Check-ins by hand" (`goal.tracking.menu`). The person's choice always wins and
  survives later edits to the name. The More options summary already said "manual check-ins" for the rest.
- **New Goal validation.** Durations longer than the period ("25 hours a day", more than 168 a week, 744 a month) and
  fractional counts ("2.5 runs") are refused with a plain reason. The deadline picker no longer offers past days, and a
  deadline of today is valid (before, a date picked for today carried a time of day and could already be in the past by
  the time Create was tapped).
- **New Goal, the early save (open item): reproduced and fixed.** With the keyboard up, iOS 27 draws the keyboard toolbar's
  floating Done on top of the right end of the pinned Create goal button (before screenshot `p5-02-objective-keyboard-up.png`).
  A tap meant to put the keyboard away (to see Milo's suggestions underneath) could land on Create goal and save the goal
  before anything was picked. It cuts both ways: on the untouched base, `GoalEditorUITests` failed at "the saved goal is on
  Today" because its tap on Create goal with the keyboard up did not save. Fix: the New Goal form no longer uses the
  keyboard toolbar; the save bar carries its own hide-keyboard button beside Create goal while the keyboard is up
  (`keyboard.done`), detected from the bottom safe area rather than keyboard notifications, which a second presentation of
  the sheet missed. `GoalEditorUITests` now asserts that nothing that hides the keyboard overlaps Create goal.
- **New Goal stays shorter with Milo's suggestions up.** The Health templates row hides while the suggestions are the next
  step (it returns with "Not now"); the optional weight link and "Not now" share one line when they fit; the card's
  subtitle is one line. Milo's card went from 428 to 358 pt.
- **Discover:** the area chip rail became one filter menu (`explore.category`).
- **Milo:** challenge idea card, four buttons to one button and a menu (`milo.challenge.create` kept; `.more` new).
- **Goal detail:** the inline Edit duplicate is gone.
- **Profile:** "Your clips" and "Saved clips" became one Clips menu (`profile.clips`).

### Left as is, and why
- The objective state of New Goal still scrolls on an iPhone 17 (More options sits about 110 pt below the fold with
  Milo's four suggestions shown). Making it fit would mean collapsing the suggestions, which are the point of that state.
- Keyboard-toolbar Done over a pinned bottom bar probably affects two more sheets with the same pattern: the activity log
  editor (`ActivityLogView`) and the nutrition sheets (`NutritionSheets`). Not in this phase's screens; not changed or checked.
- See the audit table for the screens deliberately unchanged.

### Verification
- **Package tests** (`scripts/package-test.sh test`, final sources): 1,607 Swift Testing tests in 8 runs, 0 failures.
  New: `TrackingSuggestionTests` (1, InItCore) and `NewGoalDefaultsTests` (7: focus timer default and save, reading stays
  manual, steps with Health connected and not, the person's menu choice wins, the default follows the shape, impossible
  targets, a deadline of today).
- **Lint:** `make lint`: swiftformat 0/745 files to format; swiftlint at its known baseline. `GoalEditorView` and
  `GoalEditorViewModel` were already over the type-length limit before this phase; the new menu row went into
  `GoalTrackingSetup.swift` instead of growing the view.
- **iOS build:** `make generate`, then build-for-testing `InIt-Development` / Debug-Development for the simulator: TEST BUILD
  SUCCEEDED.
- **UI tests** on a dedicated simulator ("InIt Native P5", iPhone 17, iOS 27.2, deleted afterwards), run only with the
  1-minute load average under 150:
  - `GoalEditorUITests` (one test, now also checking the hide-keyboard button doesn't overlap Create goal and the focus
    timer row): **passed** when run alone. In a 4-class batch it failed once: a tap on the unit field landed on More options
    (the More options page was open in the failure hierarchy), a layout race. Treat as flaky under load, not fixed by
    weakening. On the untouched base the same test **fails** at "the saved goal is on Today" (the overlap above).
  - `StabilizationShowcaseUITests` (2, includes Milo's suggestions picked before Create): **passed**.
  - `GymGoalSetupUITests.testGymGoalShowsAppleHealthAndTakesTheGym`: passed on the rerun (failed once in the batch in
    onboarding, "Failed to determine hittability of onboarding.interest.fitness").
  - `CirclesExploreUITests.testCirclesRecommendsAndJoinsCommunity`: **passed**.
  - **Fail on this branch and identically on the untouched base (pre-existing, not caused by Phase 5):**
    `CirclesExploreUITests.testCreateCircleShowsInviteCodeAndAppearsInList` ("owner of an invite-only circle sees its
    code") and `GymGoalSetupUITests.testOtherWorkoutGoalsAreNotHandedAGymForm` ("missing button onboarding.health.connect").
  - A temporary probe UI test (not committed) captured the before and after screenshots and measured the keyboard-up layout.
- **Not verified:** a physical device; Dynamic Type at accessibility sizes for the new rows (the footer uses `ViewThatFits`,
  the menus are system menus, but nothing was rendered large); `reduceMotion` (no new animation was added); the Discover
  filter menu open on screen (the screenshot was taken before the menu finished opening; choosing Fitness and the filtered
  result are captured); the Milo challenge "Suggest another" and "Save for later" actions after the move into the menu
  (the menu is captured open, the actions weren't tapped); `TwoAccountUITests` (needs the two-account backend), which is
  the one UI test using `milo.challenge.create`; the Profile Clips menu opening each collection.

## Phase 11: performance and architectural optimization

Branch `stabilize/perf` (worktree `~/dev/init-stab-perf`), cut from `main` at 0e343d0. A measured audit, not a rewrite:
seven hotspots changed, each with a before/after measure and a regression test, plus one unmeasured lazy list. View layouts are untouched (Phase 5 runs in
parallel); the changes are in data flow, services, view models, caching and the tab shell's environment.

### Method and load

- **Package probe** (`PerformanceBudgetTests`, Swift Testing, `.serialized`). Twelve goals in four shapes: daily yes/no,
  five sessions a week, 30 minutes a day, and 10,000 Apple Health steps a day. The nine hand-logged goals have two entries
  a day for a year (6,570 entries). Health has a daily step total for each day, already imported (1,095 entries) except
  today's. Counting decorators wrap the goal store, the completion store, the circle store and a scripted Apple Health
  provider. Each row is 5 runs, and a fresh world for each run.
- **CPU time, not wall time.** The machine's load average swung between 35 and 950 during this work. Wall time moved
  3–10× with it; process CPU time (`getrusage`, user + system) moved far less. Tables give the **CPU median**, with
  min–max in brackets. Debug build, macOS (`swift test`), Apple silicon.
- **Before** is `main` at 0e343d0 with only the probe added, run from a copy of the tree. **After** is this branch.
  The two ran one after the other: before at a 1-minute load average of 98 → 37, after at 37 → 151 (it peaked near 330
  in between).
- **Simulator** (`PerformanceUITests`, XCUITest metrics, a simulator created for this work, iPhone 17 Pro, iOS 27.2,
  Debug-Development, offline): XCTCPUMetric over 8 s of idling on Profile with Today, Milo and Circles kept alive behind it,
  and XCTApplicationLaunchMetric for a cold start into Today. Five iterations each; medians below. Even the app's own
  CPU time and instruction count moved with machine load: a first baseline run at load 200–560 measured 1.90 s and
  5.88 G instructions (18% spread), against 1.36 s and 2.65 G (0.4%) at load 26. Only runs at similar, low load are
  compared.
- **xctrace was not used.** `sample` (the macOS sampling profiler) on the probe process located the hotspots below;
  XCUITest's metrics stood in for Instruments on the simulator.

### Baseline (before any change)

| Measure (12 goals, a year of entries) | Calls per open | CPU median [min–max] |
|---|---|---|
| Today, first load (imports today's 3 step totals) | goal list 8 · entries 51 · goal 3 · single writes 3 · Health: availability 4, authorization 4, reads 1 | 4,126 ms [2,842–4,246] |
| Today, reload | goal list 8 · entries 51 · goal 3 · Health 4 / 4 / 1 | 1,346 ms [762–1,435] |
| Today, quick check-in (and the reload it triggers) | entries 53 · single writes 1 · Health 4 / 4 / 0 | 2,131 ms [1,648–2,280] |
| Today, first load after 14 days away | **single writes 45**, each saving the whole store | 7,318 ms [7,108–8,243] |
| Open a goal (`GoalDetailViewModel.load`) | goal list 1 · entries 1 · goal 1 | 27.7 ms [19.3–29.1] |
| Parts of a load: progress snapshots for 12 goals | — | 210 ms [173–358] |
| Parts: achievement replay (`AchievementCenter.refresh`) | goal list 3 · entries 24 | 378 ms [217–551] |
| Parts: costume rewards (`RewardCenter.refresh`) | goal list 2 · entries 12 | 75 ms [47–110] |
| Parts: 12 entry reads from the store | entries 12 | 10.4 ms [9.0–17.5] |
| Simulator: idle 8 s on Profile, three tabs alive behind it | — | app CPU 1.364 s [1.313–1.455] · 2.65 G instructions (load 26 → 15) |
| Simulator: cold start into Today (first frame, responsive) | — | median 4.56 s [4.12–5.69] at load ~100 → 26; 7.07 s [6.32–8.33] at load ~280 |

### Hotspots found (with evidence)

1. **Every Health import day was its own save of the whole goal store.** `TrackingCoordinator` recorded imported entries
   one at a time (`TrackingCoordinator.swift`, the import loop), and `LocalGoalRepository.record` re-encodes and rewrites
   every goal and entry on each call. After 14 days away that was 45 full saves in one load: 7.3 s of CPU in the probe.
   `sample` put 1,426 of the samples in that loop under `LocalStore.save` / `ProgressEntry.encode`.
2. **Streaks were quadratic in history.** `ProgressionEngine.streak` walked back one period at a time and filtered every
   entry for each period. A daily goal kept for a year read 730 entries 365 times, per goal, per snapshot. Snapshots
   alone were 210 ms of a reload.
3. **The entry store filtered and sorted all entries on every read.** `LocalGoalRepository.entries(for:)` is called 51
   times per Today load with 12 goals: Today itself 12, the achievement replay 24, costume rewards 12, the Health import
   3. Each call scanned all 7,665 entries and sorted the result.
4. **Day keys were written with `String(format:)`**, in three copies (`DayKey`, `CommitmentCalendar.dayKey`,
   `LocalDay.key`). Every entry is keyed by its day several times per load; `sample` showed about 8% of the achievement
   replay in `String(format:)`. The achievement backfill also worked out each daily goal's completions twice (once for
   completion events, again inside `ConsistencyStreak.milestones`).
5. **Today's loads overlapped.** Only the first load guarded against re-entry (`state == .loading`). After that, an
   Apple Health observer tick, a check-in, returning to the app and coming back to the tab each started a full load
   while others were still running. The passes interleaved at every `await`, and an older pass could finish last and
   put back what it had read before the newest change. Each load also bumps `loadCount`, which `TodayView` hands to its
   challenge, match and group-commitment sections as a reload token (five uses), so every extra pass reloaded those too.
6. **Hidden tabs kept animating.** Tabs are kept alive at `opacity(0)` (`RootTabView`). Milo's avatar is a 30 fps
   `TimelineView` that paused only for Reduce Motion or the background, and the circle garden ticks at 24 fps. Today's
   companion Milo, the Milo tab's hero and conversation avatars, and the Circles tab's pods and garden kept ticking
   behind whichever tab was in front.
7. **Friends' progress was refreshed every 60 s even while Today was hidden.** `refreshShared` reads circles, members'
   shared goals, focus rooms and presence (server calls with a backend). Its result was thrown away: coming back to the
   tab runs a full load anyway.

### Changes, before → after

| # | Change | Before | After | Regression test |
|---|---|---|---|---|
| 1 | `GoalRepository.record(contentsOf:)` (a default loops over `record`). `LocalGoalRepository` writes the batch once; the import sends one batch per goal | 45 single writes · 7,318 ms [7,108–8,243] | 3 batch writes · 2,982 ms [2,909–3,081] | `importWritesOncePerGoal` (14 days away: 0 single writes, 3 batches, 61 entries per goal) |
| 2 | Streak: a period's entries found by binary search (`qualifying` already sorts them); summed in array order, so totals are bit-identical. Unsorted input keeps the old filter | snapshots 210 ms [173–358] | 24 ms [20–28] | `StreakSearchTests` (60 random histories, searched == filtered; period boundaries) |
| 3 | `LocalGoalRepository` keeps each goal's sorted entries, rebuilt after any write | 12 reads: 10.4 ms [9.0–17.5] | 0.4 ms [0.3–0.4] | `todayLoadBudget` (pins 8 goal-list reads, 51 entry reads, 1 Health read) |
| 4 | One `DayKey.text` for all three key paths, without the format parser; the backfill computes completions once (`ConsistencyStreak.milestones(for:completions:)`) | achievement replay 378 ms [217–551] | 326 ms [238–330] | `DayKeyTextTests` (same text as `String(format:)` incl. 0, 5-digit years, negatives) |
| 5 | `TodayViewModel.load()` runs one pass at a time; calls that arrive meanwhile wait and share one more pass | 4 overlapping calls → 4 full passes | → 2 passes | `overlappingLoadsCoalesce` (and a goal saved mid-load is on screen afterwards) |
| 6 | `\.isOffScreen` environment flag set by `RootTabView` on hidden tabs; `MiloAvatarView` and `CircleGardenView` hold still there | app CPU 1.364 s [1.313–1.455] per 8 s idle · 2.65 G instructions | 0.665 s [0.608–0.806] · 1.16 G instructions | `PerformanceUITests.testIdleCostWithTabsKeptAlive` (records the metric, asserts only that the tabs open) |
| 7 | `TodayViewModel.isInFront`; the 60 s shared refresh does nothing while Today is hidden (the owner's other-phone sync still runs) | 1 refresh a minute behind any tab | 0 | `sharedRefreshOnlyInFront` (no circle reads while hidden) |
| — | Goal page history: `VStack` → `LazyVStack` | builds every check-in row on open (730 for a year at two a day) | builds the rows on screen | none: not measured, see below |

Cold start is **not claimed either way**. Nothing here targets launch (Today's load runs after the first frame), and
the five-launch medians tracked machine load more than the code: before 4.56 s (load ~100 → 26) and 7.07 s (load ~280);
after 4.93 s [4.14–5.85] (load ~20–40), 6.59 s [4.50–7.84] (load spiking to ~390) and 8.35 s [6.25–10.30] (during
the full package test run).

Whole loads, same probe: Today reload **1,346 → 609 ms** CPU [538–611]; quick check-in with its reload **2,131 → 1,240 ms**
[1,174–1,275]; first load **4,126 → 2,887 ms** [2,748–2,968]; opening a goal **27.7 → 8.3 ms** [8.2–8.7]. Call counts
per load are unchanged except the writes: the gains come from what each call costs, not from fewer calls.

### Not optimized, and why

- **The achievement replay is still the largest part of a load** (326 ms of ~520). `AchievementCenter.refresh`
  re-derives every achievement event from the whole history on every Today load, then `MiloGrowth.compute` and
  `AchievementEvaluator.unique` sort and dedupe all of them. Making it incremental means caching on a fingerprint of
  goals, entries, circles, challenges and Health observations, and deciding what "now" invalidates (welcome back,
  upcoming commitment). That's a design change with correctness risk, so it was left for its own plan.
- **51 entry reads and 8 goal-list reads per Today load.** Each read is now cheap (the store is on the device and
  indexed), so threading one snapshot of goals and entries through the services wasn't worth the churn. With a remote goal
  store (personal-goal sync, Phase 2 notes) this becomes the first thing to fix.
- **A single check-in still rewrites the whole goal file** (JSON of every goal and entry). It's one write per tap.
  Changing the storage format is out of scope.
- **Health status checks**: 4 availability and 4 authorization calls per load for one source. They don't query data (no
  samples are read), so they were left alone. Data reads per load: 1 (unchanged; the 2-minute skip window still applies).
- **`PictureURLResolver` is rebuilt on every `RootTabView` body**, so the environment value changes for every avatar.
  The cost wasn't measured, so it isn't claimed. Concurrent signed-link requests for the same picture aren't deduplicated
  either (`SupabaseProfileMediaStore.displayURL`); it needs a backend to measure.
- **`AsyncImage` keeps no decoded-image cache** (profile avatars, banners); circle pictures already have one
  (`CircleImageCache`). Not measured with real images.
- **Assets and dependencies**: the app's asset catalog is 716 KB, 692 KB of it the 1024 px app icon. All four sets are
  referenced (AccentColor and LaunchBackground from `project.yml`). Package dependencies: supabase-swift and
  GoogleSignIn only. Nothing to remove.
- **"Publishing changes from background threads"** (Phase 1): there is no `ObservableObject` or `@Published` left in the
  package or the app target, and the warning wasn't reproduced in this pass. Its source is untraced.
- **Release build on macOS**: not attempted (`FocusMatchingPreviewLab`, noted in Phase 2).

### Verification

- `scripts/package-test.sh test` (full): **1,609 tests, 0 failures**, load 113 → 32, `LifetimePerformanceTests`
  included. New: `PerformanceBudgetTests` (4 budgets, 2 probes), `StreakSearchTests` (2), `DayKeyTextTests` (2).
- `make lint`: swiftformat 0 of 745 files to format. swiftlint reports its known baseline; in the files touched here
  the two errors (`TodayViewModel` type and function length) were already there on `main`.
- `make generate`, then `build-for-testing`, scheme `InIt-Development`, `Debug-Development`, own derived data:
  **TEST BUILD SUCCEEDED**.
- UI tests, on a simulator created for this pass ("InIt Perf P11", iPhone 17 Pro, iOS 27.2), deleted afterwards:
  - passed: `DashboardUITests.testTodayFromEmptyToPopulatedAndRearranged` (quick check-in, dashboard edits, relaunch),
    `DashboardUITests.testDeveloperPreviewsOfDashboardsAndCircles` (pods and garden), `HealthStabilizationUITests`
    (steps without a goal, a tracked step goal, its goal page), `TabNavigationUITests` (all five tabs),
    `PerformanceUITests` (both, several runs).
  - First attempts at Dashboard and Health failed on the sign-up screen ("auth.submit" / "auth.start" not hittable)
    while load spiked to ~390, before any code changed here runs. Both passed on the rerun at load ~20.
  - `DarkModeUITests` didn't run: xcodebuild's launch of the app failed ("Mach error -308, server died") and the runner
    restarted past it. In two earlier runs the first test met the same launch error or a stalled automation session the
    same way; that test (`testDeveloperPreviewsOfDashboardsAndCircles`) passed when it was run on its own.
- Before numbers come from `main` at 0e343d0 plus the probe, built and run from a scratch copy, so nothing was stashed or
  reverted in the worktree.

### Not verified

- Physical device timings, battery and thermal behaviour; all numbers are a debug build on a Mac (package) or a
  Mac-hosted simulator.
- Real HealthKit: background delivery, observer ticks at launch on a device, and the size of a first read after a long
  absence. The probe scripts Health.
- The goal page's `LazyVStack` was not measured (no seeded long history on the simulator) and not seen on screen.
- With a Supabase backend: the per-load request count, signed-link requests and the shared refresh were measured only
  against in-memory and on-device stores.

## Final status (2026-12-05)

Branch `stabilize/core` holds every phase: main at 0e343d0 plus release-checks (Phase 13), native (Phase 5),
perf (Phase 11) and the UI test fixes below. Not yet merged into main or pushed.

Verified on the merged tree (69e712d and after):
- `scripts/package-test.sh test`: 1,645 tests, 0 failures.
- `make lint`: 0 of 754 files need formatting.
- `xcodebuild build-for-testing` (InIt-Development, Debug-Development): TEST BUILD SUCCEEDED.

UI tests rerun on the iPhone SE simulator after the full-suite run was stopped at load ~500:
- Fixed tests (the app was right): the Apple Health step (a running goal lists "Running workouts"), the circle
  menu and the invite code (an achievement celebration swallowed the tap).
- Passed when rerun at normal load: achievements, session persistence and sign-out, sponsored challenge, both
  circle identity tests, both Apple Health onboarding tests.
- New: `ChallengeLayoutUITests` (Req 17), the whole challenge screen before and after joining stays inside the
  SE's width. Passes.

Still open:
- `GymGoalSetupUITests.testOtherWorkoutGoalsAreNotHandedAGymForm` fails, also on untouched 0e343d0: it onboards
  with no goal and then asks for "Connect Apple Health", which the step correctly doesn't offer when nothing can
  be counted. The test needs rewriting; the app behaviour is as designed.
- The full UI suite has not had one clean end-to-end run on either simulator; it was run in parts.
- `AccessibilityLabelsUITests` and `DarkModeUITests` have not run.
- The keyboard toolbar over a pinned save bar (the Phase 5 cause of the early save) probably also exists in
  `ActivityLogView` and `NutritionSheets`; not checked.
- Migrations 0033–0035 are not deployed. Hosted is at 0045, so they would be applied out of order; needs approval.
- Physical-device checks, real HealthKit, and timings against the Supabase backend.
- A support URL and email are still needed for Settings.

### Merge into main with the notification system (2026-12-05)
- The notification system's "All done for today" check ran from `CommitmentService.settle`, which Today calls for
  every goal on every load, and each check read every daily goal's entries: 20 goal-list and 63 entry reads per
  load against Phase 11's budget of 8 and 51. It now runs only when `settle` recorded a new completion, the only
  time "all done" can become true. `PerformanceBudgetTests` passes again.
- `DailyCompletionNotifier` itself has no test (only its wording is tested). Not added here.

### Follow-ups (branch `stabilize/followups`)
- Keyboard over a pinned save bar: confirmed on the check-in correction sheet (Done at x 352–415 over Save at
  x 129–420 on an iPhone 17 Pro Max) and fixed there and on both nutrition sheets with the shared
  `HideKeyboardButton`. `KeyboardOverlapUITests` passes. The two nutrition sheets were fixed by the same layout
  but not probed on their own.
- `GymGoalSetupUITests.testOtherWorkoutGoalsAreNotHandedAGymForm` onboards with a steps goal and passes.
- `DailyCompletionNotifierTests` (3 tests) cover "All done for today"; disabling the notifier fails them.
- `AccessibilityLabelsUITests` and `DarkModeUITests` ran for the first time and pass (Max simulator).
- Package tests: 1,688, 0 failures. Lint clean.
- Still open: one clean end-to-end run of the whole UI suite; migrations 0033–0035; support URL and email;
  physical-device checks.
