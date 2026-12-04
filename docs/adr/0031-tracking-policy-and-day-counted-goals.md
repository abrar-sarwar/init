# 0031 — One tracking policy decides how a goal is checked in; weekly occasion goals count days

Status: accepted (stabilization pass, branch `stabilize/core`).

## Context
Check-ins were decided screen by screen from the goal's metric alone. A step goal fed by Apple Health still showed a "+"
on Today and opened a check-in sheet from its dashboard tile, so steps could be typed in next to Health's own count.
`TrackingPreference` said automatic tracking was "always in addition to manual check-ins".

A weekly count ("go to the gym 5 times a week", stored as 5 `sessions`, weekly) summed every tap, so five taps on Monday
completed the week. The spec for this pass asks that gym attendance count distinct days by default.

## Decisions
**`TrackingPolicy` (InItCore) is the one rule.** Built from a goal, it says whether manual check-ins are allowed, whether
they are a fallback, what input they take (`none`, `tap`, `amount`, `duration`, `timer`) and whether the goal is waiting
on the person (`needsAction`). Today's rows, the Check in menu, dashboard tiles, the check-in sheet and
`CommitmentService.log` all ask it.

- Measured automatic sources (steps, distances, sleep, energy, minutes) take no manual input. To log by hand the person
  switches the goal to manual tracking in its editor. This supersedes the "always in addition to" wording of
  `TrackingPreference` for those sources; it is the least disruptive reading that stops double counting.
- Occasion sources (Health workouts, gym visits) keep an intentional one-tap manual fallback: a workout without a
  watch still happened. It lives on the goal's page, not as a row button.
- Focus-timer goals are logged by running the timer; minutes can still be added from the sheet.

**Day-counted goals.** `GoalTarget.countsOncePerDay` (Codable, optional on disk). When on, each day's first positive entry
counts as one toward the period and the day's other entries stay in the history without adding. The rule is applied in
exactly one place, `CommitmentCalendar.countable`, which status, history, completions and the engine's snapshot and
streak all read. Manual day entries use a stable id per goal and day, so retries and other devices write the same entry.

Default: on for weekly and monthly counts whose unit names a day's occasion (`session(s)`, `workout(s)`, `visit(s)`,
`day(s)`), off otherwise. One-time totals ("10 sessions by March") only count days when asked to, so existing challenge
semantics are unchanged. Goals saved before this field existed read with the same default; entries are not rewritten.

**Celebration follows the completion record.** `CommitmentService.log` returns the `PeriodCompletion`s it wrote. A period is
written once, so "this write completed a period" is true exactly once and is what Today celebrates. Before this, Today
relied on the completion reaction posted to Milo's reaction feed, because its own reload found the period already
recorded. That worked, but only through feed ordering.

## Consequences
- Collective totals, challenges and Wrapped still sum raw entries; for day-counted goals they can show more sessions than
  the goal counts. Left for a later phase rather than changed silently here.
- Personal goals and their entries are stored on the device only (`LocalGoalRepository`); there is no server copy, so
  "synchronization across devices" for personal goals does not exist yet. The stable ids make a future sync idempotent.
