# ADR 0023: Circle achievements are decided on the server from a circle's own commitments, and are at least as hard to forge as personal ones

**Status:** Accepted · 2026-12-02

## Context
The achievement gallery had a labelled placeholder for "milestones your circles earn together". A circle is not a
person, so ADR 0016's per-person fold (`AchievementEvaluator` over one ledger) does not fit: the facts are other
people's days, which a device cannot see in full (amounts are withheld, blocks are pairwise, members come and go).
ADR 0019's authorization hardening already showed how `submit_achievement_unlock` is forged if the server trusts the
client: a person creates a challenge, contributes alone, and "completes" it. Circle achievements carry a decoration
reward, so they have to be at least that hard to fake.

## Decision

### Model (InItCore, Foundation only)
- `CircleAchievementDefinition` is a sibling of `AchievementDefinition` (same shape: stable id, `version`, copy,
  `artworkID`, rarity, `target`, optional `rewardID`, a Milo line) with its own `CircleAchievementRule`. Nine definitions:

  | Id | Rule (exact) | Target | Real members |
  |---|---|---|---|
  | `circle-first-commitment` | Together: the shared target was reached (server `completed_at`). Side by side / Friendly competition: the last day is over everywhere and the group was steady across it | 1 | 2 |
  | `circle-everyone-in` | one day on which every member expected in one Together/Side-by-side commitment kept it, with at least 3 expected | 1 | 3 |
  | `circle-steady-week` | 7 steady circle days (reward: pod decoration Fireflies) | 7 | 2 |
  | `circle-steady-month` | 30 steady circle days (reward: Lanterns) | 30 | 3 |
  | `circle-days-25/100/500/1000` | kept member-days, added up across the circle (a person's day counts once, however many commitments) | 25/100/500/1000 | 2 |
  | `circle-found-rhythm` | after 5 or more circle days with nothing kept, a day within the first 3 days back that at least half the present members (and at least 2) kept | 1 | 2 |

- **Steady** day: of the people expected that day (kept or not), `kept * 5 >= expected * 3` (60%): with two members only
  "both" qualifies, with three or four "all but one" does. A day with fewer than two people present is idle (it ends a run
  quietly); a day with fewer than two expected (rest days, pauses) is neutral: it neither counts nor breaks a run.
  Nothing is ever worded as a miss: the copy talks only about what was done, and a comeback says "You found your rhythm again".
- Days are member-local `LocalDay`s (`MemberCalendar`); a day is judged only once it is over in every zone (UTC-12).
  A member's days run from their own joining day up to, not including, the day they left or were removed.
  Blocked people (for the person evaluating) and deleted accounts are left out entirely.
- `CircleAchievementEvaluator` is a pure function of `CircleAchievementInput` (plain days per member, already derived).
  Deterministic and idempotent; each rule is pinned at n-1 / n in `CircleAchievementEvaluatorTests`.

### Anti-forgery (server and evaluator alike)
1. A **member** is real in a commitment only with kept days on **3 distinct** countable days there.
2. A **commitment** counts only with **2 real members**. A creator who contributes alone, however long, unlocks nothing.
   "Everyone in" and the month also need **3 real members** across the circle.
3. A day counts only if it began at least **24 hours after the commitment was created** (measured from UTC+14), so a
   commitment cannot be made and completed in one sitting.
4. A member whose value sat **exactly at the per-day ceiling** (`record_commitment_contribution`'s 10x bound) on **3 or
   more days** is ignored for that commitment: the ceiling is a bound, not a measurement.
5. One achievement per circle ever (`unique (circle_id, achievement_id)`); a decoration is granted to the **circle** once
   (`circle_cosmetics unique (circle_id, reward_id)`). Spawning circles does not farm anything: each circle needs real
   multi-member days of its own.
6. Only an owner or admin can apply a decoration, only to that circle's `pod_decoration_id`, and only one the circle owns;
   a trigger refuses the same write from any other path (the circle owner updating the row directly included).
7. Evaluation is rate limited (30 an hour per person and circle), bound to `auth.uid()` being a member, serialised per
   circle, and idempotent. It also runs, throttled to once a minute per circle, after `record_commitment_contribution`, so
   unlocks appear without trusting the client, and a failed evaluation never undoes the contribution.

### Privacy
`circle_achievements` stores counts only (`{members, days, version}`), plus for "First one together" the commitment id
(not personal data; it lets the members who took part get their own personal credit once). No user id, amount, health value
or name is stored in any of the four new tables except `circle_evaluation_runs` (rate-limit bookkeeping, cascades with the
account). Deleting an account therefore changes nothing in a circle's achievements. RLS: readable by circle members only,
nothing writable by API roles. The feed gets one circle-wide `achievement_unlocked` event with no actor (policy extended
for `achievement_id like 'circle-%'`).

### Client
`CircleAchievementRepository` (core) with an in-memory implementation running the same pure rules (no backend / previews),
a Supabase one (reads and an evaluation; it has no call that writes an unlock), and `CachedCircleAchievementRepository`,
which serves the last answer when offline. The gallery shows a section per circle (its unlocks and the nearest next step),
the circle's Activity tab a strip, and the `AchievementCelebrationCoordinator` queue celebrates each unlock once per member
(`CircleCelebrationStoring`), after the personal queue, never during a focus session or while editing; history older than two
days is recorded quietly. Members who took part in the "First one together" commitment get their personal credit ("Growing
Together", "Better Together", and for Together "Pod Power") through `AchievementEventPublisher`, keyed by the commitment.

## Residual risk
Two accounts held by one person can both keep days in a circle and unlock the low rungs (steady week, 25 days, first
commitment). The server cannot tell. The cost is real days over weeks, and the rewards are two pod decorations that are not
scarce or sold; the thirty-day run and "Everyone in" need three accounts. See docs/SECURITY.md.

## Consequences
- The server's SQL and the Swift evaluator are the same arithmetic written twice. `CircleAchievementSeedTests` pins the
  catalog rows and thresholds to the migration, and `supabase/tests/circle_achievements.sql` pins the SQL at each boundary.
- A newer app's unknown circle achievement id is skipped, not drawn.
- Weekly Together targets (`target_period = 'weekly'`) never set `completed_at`, so they do not complete "First one together".
