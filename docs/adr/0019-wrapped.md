# ADR 0019: Wrapped is built on the device, from local data, and sharing starts with a preview

**Status:** Accepted · 2026-12-01 (no migration, nothing applied to any database)

## Context
A weekly, monthly and yearly look back is the most shareable thing the app makes, and the easiest
place to leak: Health numbers, private readings, commitment names, other people's figures. It also
has to stay kind. A quiet week is not a bad week, and a rest day is not a miss.

## Decision

### Local, pure, no new tables
`WrappedBuilder` (InItCore, Foundation only) folds goals, entries, the achievement ledger's events,
unlocks, reward milestones and outfits, and group commitments into a `WrappedReport` for a
`WrappedPeriod`. Periods come from `Calendar.dateInterval(of:)` in the person's calendar, so
daylight saving makes 23- and 25-hour days instead of moving edges, a week starts on the app's
`firstWeekday`, and a change of time zone changes the boundary, never the data. Nothing is read from
the server and no migration is needed: **0019 is not used**.

### Stats carry a sensitivity class that nothing downstream can loosen
`publicSafe`, `personal`, `healthDerived`, `privateOnly`. `WrappedStat.init` forces
`defaultIncluded = false` for health-derived and private stats, and for stats that name commitments.
A commitment is classified from its source: Health-fed commitments feed `healthDerived` stats and
`TrackingRegistry.sharing == .personalOnly` sources feed `privateOnly` stats; neither is ever added
into a stat that can go on a card. `ShareSelection` cannot switch a `privateOnly` stat on
(`set` ignores it, `isIncluded` is false, `included(from:)` filters again), and the preview shows
those rows locked with the reason.

### Rest is neutral, quiet is warm
Consistency counts planned days only; rest days neither count nor break a run. A stat that would be
zero is omitted. A period with nothing to celebrate is a "quiet" report with its own copy. A test
scans all generated copy for a banned-word list (`WrappedCopy.bannedWords`).

### Circle Wrapped is collective-only
`CircleWrappedReport` holds totals and no member identity. Blocked, deleted and non-sharing members
add nothing; members who hide their name still count, anonymously. Totals that add up members' own
numbers need at least five contributors (`minimumContributors`, raised from three), and only members
with at least one countable completion are contributors: with a few, subtracting your own figure would
reveal another person's. Group-commitment completions are circle-level and always count.

### Sharing starts with a preview
`ShareGate` is closed until the preview screen has appeared. `WrappedViewModel.exportImage` returns
`nil` while it is closed, and a change of period closes it again. The system share sheet is only
presented from an image made after that. The card exports only the stats left on.

### Preferences are device-local
`WrappedPreferences` (default categories, whether names start on, ready notifications, last period)
live in `LocalStore` per account. They are a convenience and the preview decides what is shared, so
syncing them across devices is not worth a table. "Your week/month is ready" is a repeating local
notification (`LocalWrappedReadyScheduler`), off until switched on; permission is requested at that
moment only.

## Consequences
- Wrapped can only count what this device holds. Events from other devices appear after the
  achievement ledger syncs; a fresh install has a quieter Wrapped until then.
- Sleep and weight inputs exist in the builder (and are tested) but the app does not read them yet.
- Circle totals only include members' commitments shared with that circle and not Health-fed or
  personal-only; focus minutes of other members are not read.
