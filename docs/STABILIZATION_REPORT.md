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

## Inventory for later phases (located, not yet reproduced)
- **Settings** is a block inside `ProfileView` (Appearance & theme, Health & location access, Friends, Appearance, Replay
  the tour, then Sign out / Delete account). There is no notification, privacy or support section yet (Phase 6.2). Done in
  Phase 6; see below.
- **Notifications:** only per-circle preferences exist; no global categories, no quiet hours. Local notifications are scheduled
  for reminders, Wrapped and focus (`InItTracking/Local*Scheduler`, `LocalFocusNotifier`). There is no completion notification
  (Phases 7.1 and 7.2).
- **HealthKit:** `HKObserverQuery` runs only in the foreground; `enableBackgroundDelivery` is not used (Phase 7.3). Queries
  are confined to `InItTracking` providers and are not issued from views.
- **Dashboard editing** already supports reorder, remove, add and reset, and persists per account (Phase 8 is mostly audit).
- **Profile photo and banner** use `PhotosPicker` and are only downscaled; there is no crop. A crop view exists for circles
  (`CircleCropView`) and can likely be reused (Phase 6.1). Done in Phase 6, reusing it; see below.
- **Duplicate goals:** no check runs before creation. `GoalSuggestion.matches(goalTitle:)` and `GoalMatchingEngine` are
  reusable pieces (Phase 4).
- **Objectives and supporting commitments:** no model exists (Phase 3).
- **Emoji in UI strings:** about 28 files match an emoji range scan; the list still has to be checked by eye (Phase 9).
- **Possible overflow:** the check-in sheet's row of seven duration chips has no wrapping (Phase 10, to reproduce).

## Dependencies between fixes
`TrackingPolicy` (1.4) is the base for: the health dashboard tile behavior (2.2), New Goal's "how should InIt track it" step
(5.2), the completion-notification event source (7.1), and duplicate detection by tracking source (4). Completion results
from `CommitmentService.log` (1.2) are the hook for the centralized completion event (7.1).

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
