# ADR 0016: Achievements are a pure fold over idempotent events, with health evaluated only on the device

**Status:** Accepted · 2026-12-01

## Context
The first achievement system (`AchievementStats` + nine closures) could only count totals at the moment
it was asked. It could not date an unlock by when it really happened, could not tell a streak from a
rest day, could not be replayed after a restore, and had nowhere to put steps, focus hours, circle
commitments or seasonal windows. It also decided everything on the device, which is wrong for facts
about other people (circles, challenges) and right for facts about the person's own body.

## Decision

### Model (InItCore, Foundation only)
- `AchievementDefinition` is data: stable id, `version`, copy, `artworkID`, category, rarity, `target`,
  an `AchievementRule` enum (not closures), default visibility, optional `rewardID`, optional
  `AchievementWindow`, and two flags: `serverEligible` and `healthDerived`.
- `AchievementEvent` is a normalized fact with an **idempotency key that is stable for the real-world
  thing** (`commitment-completed:<goal>:<period>`, `focus:<entry>`, `circle-joined:<circle>`,
  `health:steps:<day>`). The same fact delivered twice, by two devices or by a replay, is one fact.
- `AchievementEvaluator` folds events (sorted by time, then key) over a definition. It reads no clock,
  calendar or repository, so the same events always give the same answer in any delivery order. An
  unlock's time is the time of the **event that crossed the threshold**, never "now".
- `AchievementLedger` is one person's whole state: events, unlocks, progress, the celebration queue
  (`unseen`), the sync queue (`pendingSync`) and up to three showcase picks. All change rules live here,
  so the in-memory and file stores behave identically.

### Guarantees (each has a test)
- **Idempotent**: replaying an event changes nothing. A day's health total that grew replaces the smaller
  one (steps accumulate through the day); the same value again changes nothing.
- **Never re-unlocks, never removes.** A version bump that raises a target keeps what was earned (and the
  version it was earned at); one that lowers a target unlocks from history, dated by the old events.
- **Out of order and late**: a late event can only move an unlock earlier. Cross-device reconcile is the
  union of unlocks with the earliest time winning.
- **Rest days never break a run, nothing shames.** `ConsistencyStreak` walks only the goal's *scheduled*
  days (`CommitmentCalendar.isScheduled`); a non-scheduled day is skipped, an open "today" is not a miss.
  "Comeback Season" is a completion after seven or more days with none, worded as a return.
- **Anti-spam**: "The Encourager" counts at most five different people per day, a person once per day;
  repeated taps on one person count once.

### One door
All events go through `AchievementEventPublisher` (InItFeatures). Existing code paths hand it facts:
`GoalEditorViewModel.save`, `CommitmentService` (entries, newly recorded `PeriodCompletion`s, focus
sessions), `AchievementCircleManager` (a wrapper around the circle lifecycle, so no circle screen
changes), `ChallengeService`. `AchievementCenter.refresh()` replays history through the same door
(`AchievementBackfill`), using the same keys, so replay and live events never double count. No SwiftUI
view evaluates a rule.

### Health
Health-derived achievements (steps, distance, flights, mindful minutes, verified workouts) are evaluated
**from local events only**. Their inputs live in the on-device ledger (excluded from backup). The server
has no event kind, column or function that accepts them (a CHECK on `achievement_events.kind`, and
`report_achievement_progress` refuses health achievements). Their unlocks are `private` by default and
are sent, as a bare unlock id, only when the person widens visibility. "Gym Regular" counts days with a
device-corroborated or attendance-detected workout; a manual check-off never counts there (evidence is
still never a weight on ordinary progress: ADR 0004).

### Server (migration 0017)
`achievement_definitions` (seeded; `AchievementSeedTests` pins it to the Swift catalog),
`user_achievements` (unique per user and achievement and per idempotency key, earliest time wins),
`achievement_progress`, `achievement_events`. RLS: own rows; a viewer sees someone's unlock only if they
chose `friends` (accepted friend) or `circles` (shared circle) and neither has blocked the other.
Writes are `security definer` functions only. `submit_achievement_unlock` **checks server-eligible
unlocks against real data** (circle membership, circle ownership, challenge contributions and targets)
and returns `rejected` otherwise; the client drops a rejected unlock from its queue and keeps the local
one. Deleting an account cascades through `profiles`.

### Sync
Unlocks queue in the ledger with exponential backoff (30 s doubling to 1 h) and their idempotency key.
`reconcile()` merges the server's list. Without a backend nothing is queued remotely and nothing pretends.

### Presentation
Artwork is drawn in SwiftUI paths (`BadgeArtwork`), five rarity plates differ by shape as well as colour
(disc, leaf-scalloped, shield, faceted gem, twelve-point sun). Motion is opt-in and off under Reduce
Motion. Unlocks are celebrated by `AchievementCelebrationCoordinator`: one at a time, from the ledger's
persistent `unseen` list, **never during a focus session** (a held screen or a running timer) **or while
an editor is open**; history replayed on a new install (older than two days) is recorded quietly.

## Consequences
- The catalog is data. A new achievement, season or annual window is a row plus a seed regeneration.
- Events are stored whole in the ledger. It is small per person; compaction can be added if it grows.
- "Day One" and the seasonal windows are provisional dates (see `AchievementSeason`) until a release date
  is fixed.
- Encouragement and several circle facts need Phase 2 emitters; the engine and the publisher API
  (`encouragementSent`) are ready, and no achievement pretends to be countable before they exist.
- Milo has no level in the product today, so "Milo's Best Friend" counts cosmetic items owned.
