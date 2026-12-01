# ADR 0017: Group commitments run in three modes, and a metric's sharing class decides what may be added or ranked

**Status:** Accepted · 2026-12-01 (not applied to any hosted database)

## Context
Circles needed more than a shared goal: people want to keep a commitment together, side by side, or
(sometimes) against each other. The risks are real. A ranking on sleep, calories or weight rewards
deprivation; a feed that reports numbers about someone's body is surveillance; reactions and
encouragement can become spam or pressure. Group challenges already existed (0012), as did
`TrackingRegistry.sharing(of:)` (personal-only, collective-only, competitive-eligible).

## Decision

### One model, three modes
A group commitment IS a group challenge row. Migration 0016 extends `group_challenges`,
`challenge_members` and `challenge_invitations` instead of adding a parallel table family.

| Mode | `ChallengeKind` | What it adds up | What the circle sees |
|---|---|---|---|
| Together | `collective` | every member's daily summaries, summed into one target (overall or weekly) | the shared ring; per-member rows with what each chose to share |
| Side by side | `parallel` | nothing; each member keeps their own (optionally individual) daily target | who kept today, each member's days kept, the group's consistency |
| Competitive | `competitive` | each consenting member's own total | a ranking among consenting members, and only on rankable metrics |

### Sharing classes decide eligibility (enforced in the type, the store and the database)
| Class | Totals | Per-member amounts | Ranking |
|---|---|---|---|
| `competitiveEligible` (steps, workouts, distance) | yes | if the member shares amounts | only with the member's explicit consent |
| `collectiveOnly` (focus time, mindful and exercise minutes, sensitive categories) | yes | if shared | never |
| `personalOnly` (sleep, active energy, stand hours, any sensitive tag) | kept days only, never the number | never | never |

- `CommitmentMetric.sharing` starts from the registry and can only get stricter: a sensitive tag (weight
  loss, calorie restriction, fasting, body composition, sleep) or the sleep category makes it personal-only; a
  sensitive category caps it at collective-only.
- `CompetitiveMetric` can only be created by a throwing initialiser. `CompetitiveRanking.rank` takes it, so
  ranking code cannot be handed a refused metric. `GroupCommitment.init` (and therefore decoding) refuses a
  competitive commitment on one.
- The server derives the class itself from `tracking_source_classes` plus tags and categories (unknown sources
  are personal-only) and rejects a ranked commitment on anything but `competitive_eligible` in a trigger. A
  contribution carrying a number for a personal-only metric, or from a competitive member who never consented, is
  refused. Consent to ranking implies sharing amounts, because that is what a ranking is made of.

### Days are the member's own
A day is a `LocalDay` (a civil date, no instant). A contribution is one derived summary per member per
commitment per local day; the server stamps its own time. Week boundaries are Monday to Sunday everywhere.
Clock changes never matter because day arithmetic never touches an instant; the only instant-to-day step is
`MemberCalendar.localDay(of:timeZoneID:)`. Nothing counts after the end day has finished in the latest time zone
(UTC-12), after an admin ended it, or after the shared target was met: completion is stored once and is final.

### Participation
`invited, joined, paused, left, removed`. Leaving keeps the original join date and past contributions (so
leaving and returning can't reset a score); removed members cannot return. Pauses and rest days (Monday to
Sunday allowance, today or later only) take days out of what is expected. Owners and admins of the circle (the
creator, for a circle-less commitment) invite, remove and end; every member can leave, pause, set rest days and
change what they share. A circle member may join their own circle's commitment directly.

### Privacy
- Other members' amounts are withheld by the server from members who chose "done or not done"; their days still
  read as kept and totals still count them (`commitment_total`).
- A member who asked not to be named appears under a stable pseudonym with no name; their past stays in totals.
- Blocked people (both directions) are filtered from rosters, contributions, totals, feed, reactions and
  unread counts, reusing `init_authorization.is_blocked_with`.
- Deleting an account cascades its participation, contributions, reactions and preferences; feed events keep their
  text but lose their actor, and events that were about the person are no longer listed.

### Circle activity
`CircleActivityEvent` has no field for a value, an amount or a measurement (a reflection test pins its fields);
`title` is only a commitment or achievement name, hidden for personal-only commitments. Events carry an
idempotency key, unique per circle. Per person and circle: a notification level (all, mentions and milestones,
muted; quiet by default), kinds hidden from their feed, and kinds they don't want published about them.
Reactions are a fixed set of five, one per person per event per kind, none on your own event, 40 a day; they earn
nothing. Encouragement is a fixed set of five kind phrases, one per person per day, five a day. Unread counts come
from a per-circle read mark that only moves forward.

## Entry points
| Where | What to render or call |
|---|---|
| Today | `CircleTodaySummaryViewModel(dependencies:).load()`, then `CircleTodaySummaryCard(summary:names:avatar:onOpen:)` per entry |
| Circles tab, circle detail | `CircleActivityFeedView(circleID:dependencies:)`; `GroupCommitmentDetailView(commitmentID:dependencies:)`; list a circle's commitments with `dependencies.groupCommitments.commitments(viewer:circleID:)` |
| Circle picture | pass `CircleAvatarSlot { id, name, size in AnyView(CircleAvatar(...)) }` to the card |
| Publishing news | `CommitmentEventDeriver.events(...)` after `contribute`, then `dependencies.circleActivity.publish` |

## Consequences
- The Today screen can render `CircleTodaySummaryCard` from `CircleTodaySummaryProvider`; `CircleRelevance.rank`
  decides which circles earn room.
- The achievement publisher builds events with `CircleActivityEvent.achievementUnlocked` and sends them through
  `CircleActivityRepository.publish`.
- Another member's exact amount is never on a device unless they chose to show it (or agreed to be ranked).
- Server completion counts everyone who counted, so a viewer who blocked someone sees a total without them
  while the stored completion instant is global. Accepted: blocks are about what you see, not about the group's result.
- Not built: push notifications for encouragement and milestones, automatic contribution from Health data
  (the tracking agent supplies derived daily summaries to `GroupCommitmentRepository.contribute`), circle pictures
  (the circle-identity session; `CircleAvatarSlot` is the integration point).
