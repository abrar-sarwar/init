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
- Manual check-ins always work. A source that is unavailable, denied or empty is skipped; it never
  produces a zero.

## Apple Health in onboarding

Onboarding offers Apple Health once, to everyone, straight after the first commitment and before
the shared pod introduction: welcome (Milo) → sign-in → introduction → interests → first goal and
commitment → **Connect Apple Health** → shared pod → participation → ready. The step does not
depend on interests, the goal's category, or whether a goal was made at all.

- "Connect Apple Health" makes one read-only request for everything `HealthKitTrackingProvider`
  reads (steps, workouts and their duration, walking and running distance, sleep). Nothing is
  written to Health, and connecting alone changes no goal: using a reading for the first goal is a
  separate opt-in on the same screen, offered only when the goal is private and the reading fits.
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
- Apple Health import (`HealthKitNutritionProvider`) reads dietary energy, protein and water. It is
  a separate permission from activity, requested only from the nutrition screen after that screen
  has said what will be read. Imported records are matched by Health's own sample identifier, so
  importing a day again adds nothing; they are read-only here.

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
| Apple Health step for every kind of first goal; Connect, "Maybe later", back, resume, unavailable | `OnboardingTests`, `DeveloperToolsTests`, `AppleHealthOnboardingUITests` |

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
   only dietary energy, protein and water, that totals match Health, and that importing the same
   day again reports nothing new. `HealthKitNutritionProvider` compiles for the simulator but has
   never read a real record.

## Unsupported here, said plainly in the UI

- Core Motion is not used.
- Any source without a provider in the current build shows "Not available in this build".
- On devices without Health (iPad without Health data), Health sources show the system's reason.
