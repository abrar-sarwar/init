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
| C3 | No empty state when everything left is automatic | — | `TodayViewModel.CheckInState`: `noGoals` (existing "Create a goal" hero), `allDone` (existing subtitle), `needsAction`, `caughtUp` ("You're all caught up!" / "InIt is automatically tracking your remaining goals.", small Milo), `trackingUnavailable` (names the sources, opens tracking settings). Caught-up is shown only when every open goal is automatic and its source can deliver (enabled, and authorized or sample data) | 5 tests in `HealthStabilizationTests`; UI: `today.caughtUp` on both simulators |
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
- ~~**Duplicate goals:**~~ done in Phase 4. Before: no check ran before creation. `GoalSuggestion.matches(goalTitle:)` and `GoalMatchingEngine` are
  reusable pieces (Phase 4).
- ~~**Objectives and supporting commitments:**~~ done in Phase 3.
- **Emoji in UI strings:** about 28 files match an emoji range scan; the list still has to be checked by eye (Phase 9).
- ~~**Possible overflow:**~~ done in Phase 10. The check-in sheet's seven duration chips now wrap.

## Dependencies between fixes
`TrackingPolicy` (1.4) is the base for: the health dashboard tile behavior (2.2), New Goal's "how should InIt track it" step
(5.2), the completion-notification event source (7.1), and duplicate detection by tracking source (4). Completion results
from `CommitmentService.log` (1.2) are the hook for the centralized completion event (7.1).
