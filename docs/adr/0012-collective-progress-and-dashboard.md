# ADR 0012: Collective progress comes from opted-in commitments, and Today is assembled from the same stores

**Status:** Accepted · 2026-11-30

## Context
A circle's "collective progress" used to be the average of whatever goals members had made visible
to it. That mixed unrelated measurements, let one person's large target dominate, and gave Today
and the circle page separate ways of counting. Today itself had grown a column of large cards with
no way to choose what it showed.

## Decision

### Shared goals and opting in
- A circle has **shared goals** (`CircleGoal`): a title and an optional area, set by the owner or
  an admin. A shared goal holds no numbers.
- A member takes part by **linking one of their own commitments** to it (`CommitmentShare`). It is
  always the member's own action, one commitment at a time, and undone the same way. Leaving the
  circle ends every link the member made there.
- Linking shares how far along the member is, as a fraction. It does not make a private goal
  visible: other members see a linked commitment's name only if its owner already shows that goal
  to the circle (`CollectivePolicy.showsTitle`).

### How the number is made (`CollectiveEngine`, pure)
For one shared goal and one week:

| | |
|---|---|
| Completion of a daily commitment | days this week on which the day's target was met ÷ days in the week |
| Completion of a weekly commitment | progress this week ÷ the weekly target, capped at 1 |
| Completion of a one-time target | progress so far ÷ the target, capped at 1 |
| A member's share | the average completion of the commitments they linked (0…1) |
| **Numerator** | the sum of every taking-part member's share |
| **Denominator** | the number of members taking part |
| Collective progress | numerator ÷ denominator; **nothing** (not 0%) when nobody takes part |

Several shared goals combine by counting every (member, shared goal) pair once.

Each person is measured against their own target, so 5 pages a day and 50 pages a day count the
same when both are kept. Nothing is ranked: contributions are returned in an order unrelated to
progress and carry a fraction, never the amount behind it.

### What is handled, and how
| Case | Behaviour |
|---|---|
| Membership changes | Only current members count. A leaver drops out of numerator and denominator together. |
| Changed commitments | An unlinked or archived commitment, or one since connected to Apple Health, stops counting on both sides. |
| Duplicate events | Entries are keyed by id; a repeated entry counts once. A share handed in twice is one share. |
| Time zones and week boundaries | The week is `Calendar.dateInterval(of: .weekOfYear)` of the calendar the progression engine already uses for personal weekly goals (device time zone and first weekday). |
| Linking midweek | The week starts on the day of linking, so nobody begins behind, and nothing from before the opt-in day is used. |
| Deleted progress | The figure is recomputed from the entries that exist, so it drops. The garden (below) does not. |
| Private goals | Count if linked; never named unless already shown to the circle. |
| Blocked users | Counted in the totals, which are the same for every member, but not listed individually to the person who blocked or was blocked (ADR 0010). |
| Missing data | A member with no check-ins this week counts as 0 with `hasData == false`, shown as "no check-ins yet", not as a failure. |
| Empty circles | No figure at all. |

### Apple Health stays private
The existing rule is kept and extended: an entry whose source is HealthKit is never counted
(`ProgressEntry.isShareable`), and a commitment filled in from Apple Health cannot be linked at all
(`CollectivePolicy.ineligibility == .appleHealth`). Shared progress is built only from commitments
the member checks in themselves and has separately opted in.

### The garden
Each circle has a `CircleGrowth` record: every (week, shared goal, member) that finished adds one
"finished week". Stages are thresholds of that count (seed 0, sprout 1, growing vine 5, shared pod
15, flowering garden 40) and each stage unlocks a free pod decoration. The record is only ever
added to: a quiet week, deleted progress or a member leaving cannot shrink it. Weeks that ended
while nobody opened the app are caught up (four weeks back) the next time anyone does. Milestones
are announced once per member (`seenMilestones`).

### One source for Today and the circle page
`CollectiveService` is the only place that assembles the inputs. The circle page reads
`state(for:)`; Today reads `contributions()`, which is the same state filtered to the viewer. A
check-in is one `ProgressEntry`; the personal snapshot and the collective fraction are both
computed from it.

### Today as a dashboard
- `DashboardPlanner` (pure) decides which modules belong: by default only modules a person's goals
  back, so nobody is shown a health or nutrition tile they did not ask for. Edit Dashboard adds,
  removes and reorders; the arrangement is stored per account (`DashboardStoring`).
- `DashboardService` works out what each module shows from the real stores. A module never shows
  a zero for a missing reading: it says "No reading yet", "Not connected" or "Nothing logged".
- `ActivityLogBuilder` (pure) turns progress entries, meals and achievements into one log. A
  reading that updates in place (today's steps, one entry id per day) is one line that changes.

## Consequences
- The old average (`ProgressionEngine.collective`) is still used by the circle's member list and
  leaderboards, which are about goals shown to the circle. Shared goals are the new, explicit path.
- Everything is stored on the device in development (`collective.json`, `nutrition.json`,
  `dashboards.json`). No server tables or migrations were added; a backend would have to enforce
  who may link what.
- Collective progress is by design not comparable across circles or people.
