# 0032 — One source of truth for goal progress

Status: accepted (stabilization pass, branch `stabilize/core`).

## Context
ADR 0031 made a gym goal of "5 sessions a week" count distinct days, but only inside the goal's own status. Circles,
challenges, costume rewards, Wrapped and the activity log each turned raw entries into progress themselves. Five taps on
Monday were 1 of 5 on the goal but still 5 of 5 in a circle and 5 sessions in a challenge. A workout logged by hand and
then imported from Apple Health counted twice. Completions found on Today's load were celebrated once per goal,
one at a time over several loads, and never reached a notification. A goal created a minute after the dashboard read
today's steps didn't count them until the next device read. Lowering a target could complete earlier days.

## Decisions
**Four layers, kept apart.**

1. **Recorded activity**: every `ProgressEntry` as stored. It is never rewritten or deleted to fix a count. The activity
   log, a goal's history and Wrapped's "logged in all" show it.
2. **Qualifying activity**: `CommitmentCalendar.qualifying(_:for:asOf:)`. It keeps the goal's own entries, from its
   start, not in the future. It keeps each identifier once, with the later copy winning. On a day the device recorded a
   workout or visit, it drops manual fallbacks for goals counted from occasion sources. For day-counted goals it keeps
   one entry per day, counted as one.
3. **Goal progress**: `status`, `periods`, `days` and `ProgressionEngine.snapshot`, all totals of (2).
4. **Completion events**: `PeriodCompletion` in `CompletionBook`, one per goal and period, with id `goal|periodKey`.

Every consumer that turns entries into progress reads (2):

- the goal itself;
- `CollectiveProgress` (circles);
- `GroupChallengeRules` and `ChallengeService`;
- `ConsistencyEngine` (costume rewards);
- `WrappedBuilder`;
- `ActivityLogBuilder`, whose "completed" lines are now the calendar's completions rather than its own sum.

Group commitments were already one contribution per member per day, and achievements were already a fold over
completion records and day-keyed events, so neither changed.

**Existing activity and edits.**

- Readings from the day a goal is created count when their period reaches into the goal's life. Today's 6,200 steps
  count toward a 10,000-step goal made this afternoon. Earlier days don't.
- A sync that skips the device read because it read recently still gives goals what is already stored. That is how the
  dashboard's steps reach a goal made a minute later.
- `Goal.targetSince`, optional on disk, records when the target last changed. Periods that ended before it are never
  completed afterwards, and costume rewards credit only days from the change onward. An edit keeps the goal's own
  `countsOncePerDay` choice instead of resetting it to the default.

**Completions that arrive without a tap.**

- `CommitmentService.settle(_:entries:announce:)` stays the one place completions are written.
- Today's load passes `announce: true`, because what it finds was not tapped: an Apple Health import, a restore.
- Fresh completions, those reached within the last 12 hours, go through the existing `ReminderScheduling` protocol
  (`announce`). The local scheduler delivers them with the completion's own id, so the same completion is one notification
  on every load.
- A check-in the person makes is settled by `log` first, so it is celebrated in place and never also notified.
- When one load finds several completions, Milo celebrates once and the queued per-goal reactions are dropped.

## Consequences
- **Why one function and not a stored "qualifying" table:** the rule depends on the goal's current shape (day counting,
  source), so it is derived, never stored. Raw history stays intact and a rule change re-derives everything.
- **Cost.** `qualifying` now runs in more places. It was rewritten to dedupe in one pass and to compare dates before
  building id strings. Measured, debug build, 12 goals × 730 entries: engine median 152 ms before this ADR, 172 ms
  with the first version, 141 ms after the rewrite. Today's load median 610 ms before and 614 ms after.
- **Merge note:** `feature/notification-system` (ADR 0034, another session) edits the same files and adds a delivery
  policy. `CompletionAnnouncement` should be delivered through that policy once both land. Keep the id, freshness,
  no-manual and sensitive-title rules.
- **Not decided here:** notification categories, quiet hours and settings (Phase 7). Announcements honour the system
  permission only. HealthKit background delivery is still off, so "closed app" means "reconciled on next open".
- **Sync.** Personal goals are device-local. Completion ids (`goal|periodKey`), day check-in ids and import ids are already
  stable and deterministic, so a future sync can be idempotent. See the stabilization report for what sync requires.
