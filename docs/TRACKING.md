# Automatic tracking

How InIt turns device signals into progress, what is verified, and what still needs a real iPhone.

## Shape

```
HealthKit / Core Location / sample data        (InItTracking, InItFixtures)
        │  TrackingProvider.events(for:since:now:)
        ▼
TrackingEvent  ── upsert by source + dedupKey ──▶ TrackingStore (device-local)
        │  TrackingImporter.entries(from:for:now:)        (InItCore, pure)
        ▼
ProgressEntry with an id derived from goal + source + dedupKey ──▶ GoalRepository.record
        ▼
ProgressionEngine (unchanged: never imports a device framework)
```

- A goal opts in with `tracking == .automaticWhenAuthorized` and a `trackingSource`. Only sources
  that fit the goal's metric and category are offered (`TrackingImporter.suitableSources`), so a
  reading goal never leads to a Health prompt.
- `TrackingCoordinator.sync()` runs when Today loads, after connecting a source, and from
  "Sync now". It is idempotent: the entry id is a pure function of goal, source and dedup key, and
  `record` replaces by id.
- Manual check-ins follow `TrackingPolicy` (ADR 0031): a goal fed by a measured source (steps, distance, sleep,
  energy, minutes) takes none, so nothing is counted twice; a goal fed by workouts or gym visits keeps a one-tap
  manual fallback on its page; manual goals always take check-ins. A source that is unavailable, denied or empty is
  skipped; it never produces a zero.
- Progress is read from one function (ADR 0032): `CommitmentCalendar.qualifying`. Goals, circles, challenges, costume
  rewards, Wrapped and the activity log all count the same qualifying activity; raw entries are never rewritten.
- Existing activity: a reading counts toward a goal when its period reaches into the goal's life, so today's steps
  count toward a goal made this afternoon and earlier days don't. A sync that skips the device read because it read
  recently still imports what is stored. Editing a target (`Goal.targetSince`) never completes earlier periods.
- Completions that arrive without a tap (an import found on Today's load) are announced once through
  `ReminderScheduling.announce`, with the completion's id as the notification id, only within 12 hours of the
  moment, and never for a check-in the person made. Several at once get one Milo celebration.
- Today's steps are on the dashboard without any goal once Health is connected (`DashboardContext.readsDailySteps`).
  Active energy is an optional tile. Weight is not a dashboard reading yet (it is read only for weight goals).

## Apple Health in onboarding

Onboarding offers Apple Health once, straight after the first commitment and before the shared pod
introduction: welcome (Milo) → sign-in → introduction → interests → first goal and commitment →
**Apple Health** → shared pod → friends → ready. The step is always shown, but what it asks for is
decided by what the person chose, by one rule:

> The types requested are the union of the Health readings the chosen commitments use
> (`TrackingRegistry.suitableSources` per commitment, the first Health source that fits it, private
> commitments only), plus **sleep only** when the person turns on the optional Sleep row.

- One mechanism: `OnboardingViewModel.healthSourcesToRequest` →
  `TrackingRegistry.onboardingHealthRequest(commitmentSources:includeSleep:)` →
  `AppleHealthAuthorizing.requestHealthAuthorization(for:)` → `HealthKitTrackingProvider.readTypes(for: [sources])`,
  which is the union of the per-source `readTypes(for: source)` rules. (`TrackingRegistry.onboardingHealthSources`,
  the old fixed five-reading list, is retired.) Optional personal insights are never part of a scoped request.
- A person whose commitments Health cannot count (everything is checked in by hand), and who leaves
  Sleep off, gets **no Health prompt**: the step says there is nothing to connect and moves on.
- **Sleep is optional and explained.** The step has a "Sleep" switch, off by default, with one plain
  sentence ("Let InIt read how long you slept, only if you want sleep goals to count by themselves.").
  It is not shown when a chosen commitment is already a sleep commitment (sleep is then one of its
  readings). Sleep stays available later from Tracking Settings; it is never implied by choosing
  other commitments.
- "Connect Apple Health" makes one read-only request for exactly those readings. Nothing is
  written to Health, and connecting alone changes no goal: using the readings for the commitments is a
  separate opt-in on the same screen, offered only when the commitment is private and a reading fits.
- "Maybe later" continues. The goal stays on manual check-ins, and Tracking Settings can connect later.
- Where Health can't be used the step still appears, says why, and offers "Continue".
- The saved draft records only that the step was answered (`OnboardingDraft.answeredAppleHealth`),
  never what Health allowed. A draft that is past the step without that answer, including one from
  a build that had no such step, resumes on it.
- Developer Tools replay and previews always use `ScriptedAppleHealthProvider`, labelled on screen
  as simulated. Only real onboarding, or the separately confirmed developer request, asks the device.

## Nutrition

Optional and private. Meals, a daily calorie target and optional protein and water targets live in
`NutritionRepository` on the device (`nutrition.json`, left out of backups); there is no server
table for them and nothing about them reaches circles, challenges, leaderboards or sponsors.

- Remaining calories are the target minus what was logged. A day with nothing logged has no
  "remaining": missing records are never read as zero eaten. The target is whatever the person
  set and is never moved by exercise.
- Manual records can be edited and deleted. The same manual record entered twice within two
  minutes is refused once.
- Apple Health import (`HealthKitNutrition`, the only nutrition reader) reads dietary energy, protein,
  carbohydrate, fat and water. The earlier three-type `HealthKitNutritionProvider` was retired; what it
  did well was kept: records are limited to the window up to now, zero values are skipped, and each
  Health sample is used once (by its own identifier). Nutrients written by the same app at the same
  moment are put back together as one food item, and imported records are matched by a stable key, so
  importing a day again adds nothing; they are read-only here.
- Permission is its own request and purpose-specific. The nutrition screen asks Health per measure
  (`NutritionHealthReading.requestAuthorization(for: Set<NutritionMeasure>)`): when targets are set it
  asks only for what they use (a water target requests `dietaryWater` and nothing else, a protein target
  only `dietaryProtein`), and imports read only the measures connected. All five types are requested only
  from the explicit "Import everything" action, after the screen has said what they are. Readers that only
  implement the whole-screen request keep working (the per-measure calls forward to it).
- Nothing in nutrition is a calorie-restriction or weight-loss competition: there is no ranking, no
  shared total and no leaderboard that reads nutrition.

## Activity rings

`healthkit.ring-move`, `ring-exercise`, `ring-stand` (one reading a day: value / the ring's own goal) and
`healthkit.rings-closed` (1 on a day all rings that have a goal were closed, 0 on a day a summary exists
and they were not). Read-only from `HKActivitySummary` by day; pure model in `InItCore/Tracking/ActivityRings.swift`.

- A day Health has no summary for yields no event: no data, never three empty rings. A ring whose goal
  is 0 is "not measured" and yields no event.
- A "close my rings" commitment (yes/no) is offered `rings-closed` by the registry.
- Sharing: Move and Stand are `personalOnly`; Exercise and closed-all are `collectiveOnly`.
  None is rankable.

## Sleep consistency and weekly trend

Pure functions over nightly `healthkit.sleep` events (`SleepAnalysis`). Consistency is the circular
spread of bedtime and wake time (midnight is not special) and of nightly length over the last 14 nights,
shown as Steady / Mostly steady / Varies; it needs 4 nights. The weekly trend is the average of the last
7 calendar days against the 7 before it (3 nights needed on each side; "about the same" within 15
minutes). Times are read on the calendar's own clock and days are counted as calendar days, so DST
changes and time zones do not make a steady routine look irregular. Sleep is `personalOnly`, has no
ordering, and the wording is plain and non-medical (a test scans for medical words).

## Personal insights (optional)

Resting heart rate, heart rate variability (SDNN) and cardio fitness (VO2 max). Off by default; each has
its own switch in Tracking Settings > Personal insights, requests only its own Health type when switched
on, and is read only while on. Shown only to the person, as the last 7 days against their own
preceding 30-day usual ("a little higher / lower / about where it usually is"), and only once there
are about a week of readings and a week of baseline; a missing day is skipped, never zero. All three are
`personalOnly`: never shared, never in a total or a ranking.

Respiratory rate was deliberately **not** implemented. It is only recorded during sleep on some
watches, is noisy, and has no purpose here beyond what sleep and resting heart rate already give;
presenting it invites reading it as a medical signal, which InIt does not do.

## Per-integration controls

`TrackingStore` keeps, on the device, a per-source on/off choice (`sourceSwitches`; everything is on
unless turned off, insights are off unless turned on) and the last successful read per source.
`TrackingCoordinator.sync` skips a disconnected source without reading or requesting it and says so;
"Connect" turns it on and asks only for that source's own types. "Disconnect" never revokes the system
permission (only Settings can); it stops InIt reading, and goals using it fall back to check-ins by
hand with their history untouched. A revoked permission or a late Health sync produces no entries and
no zeros; the next read looks back over the last days again, and the report says Health may still be
catching up.

## The "Automatically tracked" card

`AutomaticallyTrackedCard` (editor tracking page and goal detail). Shows the provider's icon, why it is
asked for (`TrackingRegistry.permissionReason`, never the framework's name), connection, whether this
commitment is being filled in, last successful read, other sources that fit, Connect / Disconnect /
"check-ins by hand instead", and a link to the system's Settings when access is off. The best source
is recommended first. In the editor changes land on the draft; on goal detail they save the goal
(`GoalTrackingChange`). The editor's older Apple Health block remains below the card for now (UI test
identifiers depend on it); the two stay in step through the same draft.

## Commitments: thresholds and units

Rest days, "every few days" and chosen weekdays already existed (`GoalSchedule`, `CommitmentCalendar`)
and are reused unchanged. Added: `GoalTarget.bound` (`atLeast`, the default, or `atMost`), minutes/hours
entry for durations, and kilometers/miles/meters for distance goals with exact conversion
(`TargetUnit`). A ceiling is judged when its period ends, only when something was recorded; mid-period
it is just "so far", over it is a plain fact, and no data is no data. Persistence is backward
compatible (`bound` is read with a default; tested). Limit goals earn no streak, achievement, costume
day, reminder or log completion, never read as "complete" on a ring, and cannot be added into shared
totals or rankings; that containment is deliberate until they get their own reward design.

## Sharing classes in the app

One policy decides every shared use (`SharingPolicy`, used by `ChallengeEngine.progress`,
`circleRanking`, `LeaderboardEngine.Input(ranked:)` and `CollectivePolicy`):

| Source class | Shared total | Individual ranking | Completion tick |
|---|---|---|---|
| Hand-entered (no automatic source) | yes | yes | yes |
| `competitiveEligible` (steps, distance, workouts, gym) | with consent | with consent | with consent |
| `collectiveOnly` (exercise, mindful, focus, closed-all) | with consent | never | with consent |
| `personalOnly` (sleep, energy, stand, Move, insights) | never | never | with consent (at most) |

Consent is `Goal.sharesProgress`, off by default and off for every goal saved before it existed,
switched on per commitment under More options > Tracking. Frozen challenge commitments carry the
source and consent as at join time. Health-fed commitments remain excluded from shared goals
(`CollectivePolicy`) as before; the policy only adds to that. Raw readings never travel: nothing in
`InItSupabase` mentions tracking events or HealthKit, and a package test scans the folder for that.

## Evidence

| Classification | Produced by |
|---|---|
| Device-corroborated | HealthKit readings, the focus timer, a gym visit that overlaps a recorded workout |
| Attendance detected | A gym visit on its own (20+ minutes at a saved place) |
| Inferred | Reserved for future integrations |
| Self-reported | Manual check-ins |
| Unconfirmed | Not yet classified, and all sample data |

These describe available evidence, not proof. Every class counts in full (`progressWeight == 1`).
A workout away from a saved place is simply a workout; nothing in the product reads a missing
visit as dishonesty.

## Privacy

- Saved places and raw arrivals/departures live only in `TrackingStore` on the device. There is no
  server table for them (see `supabase/migrations/0002_product_expansion.sql`).
- An attendance event's timestamp is noon of that day, not the arrival time, and the derived
  progress entry carries no place name or coordinates.
- Visits older than 60 days are dropped; removing a place removes its visits.
- Health data is read-only and never used for sponsor targeting, eligibility or analytics.

## Verified in this repository

| What | How |
|---|---|
| Dedup, unit conversion, dwell/merge rules, evidence upgrade, arrival-time privacy | `TrackingTests` |
| Idempotent sync, denied/unavailable handling, no re-prompt after denial, editor source choice | `TrackingFeatureTests` |
| Countdown from timestamps, relaunch survival, cancel, history, idempotent logging | `FocusTimerTests`, `TrackingFeatureTests`, `TrackingUITests` |
| Sample-data sync end to end in the simulator | `TrackingUITests` |
| `InItTracking` compiles against the iOS SDK | simulator build |
| Apple Health step for every kind of first goal; the request rule (chosen commitments + optional sleep, none when nothing is chosen); Connect, "Maybe later", back, resume, unavailable | `OnboardingTests`, `DeveloperToolsTests`, `AppleHealthOnboardingUITests` |
| Rings, sleep consistency and trend (incl. DST and time zones), insights trend and opt-in, units, limits, sharing policy table, Codable migration, no raw uploads in `InItSupabase` | `TrackingPhaseOneTests` (package) |
| Disabled source not read or requested, last-sync recording, card states and actions, editor bounds and units, nutrition per-measure API | `TrackingControlsTests` (package) |
| A scoped request equals the union of the per-source types, no sleep unless named, insights never; five nutrition types; per-measure types; ring and insight types; no respiratory rate | `HealthAuthorizationTests` (iOS simulator) |

## ⚠️ Not verified: needs a real device

The simulator has an empty Health store and cannot be driven through region events from a test.
Sample data proves the pipeline after the provider, nothing about the providers themselves.

1. **HealthKit entitlement and prompt.** Build to a device with a development team that has the
   HealthKit capability. Connect Steps on a goal; confirm the system sheet lists only that type.
2. **Daily totals.** Compare a day's steps and walking distance with the Health app, including a day
   the watch synced late (the two-day overlap should revise, not duplicate).
3. **Anchored workout query.** Record two workouts, sync, record a third, sync: exactly one new entry.
4. **Sleep.** A night tracked by both phone and watch must not double count.
5. **Observer query.** With InIt open, add a workout in Health and confirm it appears without a
   manual sync. Background delivery is not enabled (needs its own entitlement).
6. **Denial and revocation.** Turn access off in Settings › Health: no new entries, no zeros,
   existing history untouched, manual check-in still works.
7. **Gym visits.** Save a place, stay 20+ minutes with InIt open, confirm one "Attendance detected"
   entry; with a workout recorded during the stay it should read "Device-corroborated".
   "While Using" authorization only sees visits while the app runs; closed-app detection needs
   "Always" authorization and the location background mode, which are intentionally not requested.
8. **Deleted workouts.** Removing a workout in Health does not yet remove its entry (the anchored
   query reports deletions; applying them is not implemented).

9. **Nutrition import.** On a device with dietary records in Health (from another app), open
   Nutrition, read the explanation, allow access, and import a day. Confirm the system sheet lists
   only the five dietary types (energy, protein, carbohydrate, fat, water), that totals match Health, and that importing the same
   day again reports nothing new. `HealthKitNutrition` compiles for the simulator but has
   never read a real record. Also check a water-only request lists only dietary water.
10. **Activity rings.** On a device with an Apple Watch, compare a day's Move, Exercise and Stand with
   the Fitness app, and confirm a day with no summary shows nothing. Never run on a real device.
11. **Insights.** Switch one on and confirm the system sheet lists only that type. The trend needs a
   month of readings, so check it after one. Never run on a real device.
12. **Sleep consistency across a time-zone trip or DST change** on a real device's data.
13. **Existing steps on a new goal (stabilization Phase 2).** Walk a few thousand steps, create "Walk 10,000 steps every
   day" in the afternoon: the goal shows today's steps at once, and yesterday's total is not counted.
14. **Completion while closed.** With InIt closed, pass a step target; open InIt that evening: one notification, one Milo
   celebration, and none on the next open. With notifications denied: the celebration only.
15. **Two devices.** Personal goals don't sync yet, so two iPhones each count their own Health reads; the same Apple ID's
   Health data is merged by Health itself before InIt reads it. Nothing to verify until goal sync exists.
16. **Battery.** Leave InIt in the foreground for 30 minutes with three Health-tracked goals: observers coalesce changes
   (1.5 s) and reads are skipped within 2 minutes of the last one. Check Settings › Battery for InIt's share.

## Automatic group contributions (ADR 0021)

A member can link one of their own sources to a group commitment (`GroupCommitmentTrackingLink`, on the device, never
uploaded). After every `TrackingCoordinator.sync` (same triggers, same gate, same recent-sync window) the
`GroupContributionSyncService` derives one number per local day from the local events, and sends only the days that changed
since the server last acknowledged them. What leaves the phone: commitment, day, a number in the commitment's unit (or a tick
for personal-only metrics), and a flag. Never readings, sample ids, device or source names, or times of day.

- Missing data is not zero; revoked permission, a turned-off integration or sample data send nothing and keep what was sent.
  The state appears as a line in the sync notes.
- A late Health sync may revise a day up or down for seven days; older sent days are left alone.
- Offline: queued with backoff (1 minute doubling to 6 hours); "Sync now" retries at once. A failed read of the commitments
  records a retry-after too, so opening Today repeatedly does not retry. A refusal about the member's standing (a block, left,
  removed, ended, no consent) stops sending for that commitment until the member's settings change; the server's plain
  "false" for one day is skipped and retried later without suspending anything.
- Today never waits for this: the send starts after first paint, in the background, and is cancelled when Today leaves.
- "By itself" asks for that source's own access when chosen and falls back to by hand if it is not granted. If access is
  later withdrawn, the commitment and Today's row say "Apple Health isn't connected, so nothing is counted yet." (Connect, or
  Count it myself) and the hand check-in works meanwhile.
- Sleep commitments are counted in hours (default 7): a night counts when it reaches the threshold, and only done or not is
  shared. A member who shares "completion only" in side-by-side or competitive commitments sends no amount at all.
- Leaving a commitment stops and forgets the device-side outbox; the server keeps past contributions.
- Precedence: a commitment linked to an automatic source is fed by the aggregate alone; manual check-ins are for commitments
  linked by hand.
- Manual check on a device: link steps to a commitment, walk, background and reopen, confirm the day arrives once, revise by
  syncing Health later, switch Health access off in Settings and confirm nothing is sent. None of this has run against real
  Health data.

## Unsupported here, said plainly in the UI

- Core Motion is not used.
- Any source without a provider in the current build shows "Not available in this build".
- On devices without Health (iPad without Health data), Health sources show the system's reason.
