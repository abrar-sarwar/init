# Challenges, leaderboards and achievements

Source of truth for how community progression is scored. The formulas below are implemented in
`InItCore/Challenges/ChallengeEngine.swift` and pinned by `ChallengeTests`.

## Kinds

| Kind | What it is | Ranking |
|---|---|---|
| Together (collective) | Everyone adds to one shared target | Optional contributor board, off by default |
| Side by side (parallel) | Everyone keeps their own commitments over the same dates | Never |
| Friendly competition (competitive) | People who opted in are ranked on something comparable | Always |

Not every goal is a competition: a goal only takes part in a challenge when its owner brings it.

## What counts

A progress entry counts toward a challenge when all of these hold:

1. it is on a goal the participant brought when joining;
2. it falls inside the challenge dates, on or after the day they joined, and not in the future;
3. its value is positive;
4. the challenge's evidence rule accepts it (`Any check-in`, or `Timed or device-recorded`).

The evidence rule only decides what counts *in the challenge*. The entry still counts in full
toward the person's own goal; evidence never discounts personal progress.

## Measures

| Measure | A person's contribution |
|---|---|
| Hours | sum of counted seconds on duration goals |
| Amount (unit) | sum of counted values on goals counted in the same unit |
| Sessions | number of counted entries |
| Own commitments | completion ratio (below) |

Units are never mixed. A challenge that spans different goals uses the commitment ratio, and its
group number is the average ratio, not a sum.

## Completion ratio

```
ratio = completed scheduled units / planned scheduled units        (0…1)
```

- A **unit** is one day for daily goals, one week for weekly goals, the whole target for one-off goals.
- Each unit earns `min(1, amount logged in the unit / target)`. Extra in one unit never makes up
  for another, and a unit never earns more than 1.
- **Rest days**: per calendar week, `restDaysPerWeek` daily units are removed from the plan, lowest
  first. Five met days out of seven with two rest days is a perfect week.
- **Unfinished periods are not held against anyone**: today (or this week) joins the plan once it is
  met, or once it is over.
- **Frozen targets**: the target, metric and cadence are copied when the person joins
  (`ChallengeCommitment`). Editing the goal afterwards changes personal progress, not the ranking.
- No planned units yet means no score, not a zero.

## Ranking

- Score: competitive challenges with a summed measure use `min(contribution, target)`, so the
  target is the most one person's effort can count for. Ratios are already capped at 1.
- Standard competition ranking: equal scores share a rank and the next rank is skipped (1, 1, 3).
- Order inside a tie is by user id only. The uncapped amount is never a hidden tiebreak.
- People with nothing countable are left off the board rather than listed last.
- One board is saved per day; the difference from the previous day's board is the rank change.
  The board of a finished period is final and never rewritten.

Circle boards (weekly and monthly) use the same ratio over the calendar week or month, on the
non-sensitive goals each member shares with that circle, with one rest day a week. They use the
goal's current target, since there is no join moment to freeze.

## Safety rules

- Finance, recovery, habit reduction, wellness and sleep are never ranked. A competitive
  challenge cannot include those categories or belong to a circle focused on them, a contributor
  board is switched off for them, and such goals cannot be brought into any ranked challenge.
  They can take part in together and side-by-side challenges, which show group progress and
  milestones only.
- Others see a participant's total or percentage, never the goal's title or entries.
- Only the circle's owner and admins create, edit or delete its challenges. After the start, the
  kind, measure, target, categories, evidence rule, dates and rest days are locked for everyone.
- Joining is idempotent; leaving never touches goals or progress.

## Achievements

Defined in `AchievementCatalog`. They count totals (goals created, commitments met, distinct active
days, focus sessions, circles and challenges joined, contributions, challenges finished). Nothing
counts consecutive days and nothing can be lost. Some unlock free Milo cosmetics; none can be bought.

## Development vs production

Everything above runs on the device against the local development store, including sample members.
With a backend, standings and achievements must be computed server-side from authorised data; the
client would display them. See `docs/EXPANSION_INTEGRATION.md` for the schema this implies.
