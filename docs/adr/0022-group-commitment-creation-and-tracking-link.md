# ADR 0022: Anyone in a circle can start a gentle group commitment; the circle is invited, and each person's counting method stays on their device

**Status:** Accepted · 2026-12-02 (migration 0021 not applied to any hosted database)

## Context
ADR 0017 built the three modes and the rules for what may be added or ranked, but nobody could start one from the
app, only owners and admins could create anything on the server, nobody was invited, and there was no home for the
question "which of my own sources feeds this commitment?" (another worker connects the automatic path).

## Decision

### Who may start what
| Circle role | Together | Side by side | Friendly competition |
|---|---|---|---|
| owner, admin | yes | yes | yes |
| member | yes | yes | no |
| not in the circle | no | no | no |

`CommitmentCreationPolicy` (InItCore) states it; `CreateGroupCommitmentViewModel` hides what the role can't start
and explains why in a kind sentence; `InMemoryGroupCommitmentRepository` enforces it; `create_group_commitment`
(migration 0021) enforces it again, so a modified app gains nothing. Ranking is still refused for weight, calories,
fasting, body measures, sleep, personal-only and collective-only metrics, and for anything with no source the server
can classify (a custom "something else" is therefore never rankable). Starting commitments is capped at five per
person per rolling day so a member cannot flood a circle with invitations.

### Invitations
Creating a commitment in a circle writes a pending `challenge_invitations` row for every other circle member who is
not blocked with the creator (either direction). `list_group_commitments` already reports that as state `invited`.
- Accept is `join_group_commitment`; decline is `respond_to_challenge(false)`; both existed (0016, 0019). The
  repository protocol now has `decline` and `overviews(viewer:circleID:)` (each commitment with the viewer's state
  and who asked, via the new `list_my_commitment_invitations`).
- An owner or admin asks again with `invite_to_commitment`: declined, withdrawn and left invitations become pending
  again. A removed member is never invited and cannot rejoin. Blocked people are never invited, never shown the
  invitation and cannot join. Deleted accounts cascade away as before.
- The card says what is asked, who started it and what is shared ("done or not done" versus "the amount too"). For a
  friendly competition, being ranked is its own switch, off unless the person turns it on, and it implies sharing the
  amounts the ranking is made of.
- Members who join their circle after a commitment started are not invited retroactively; they still see it and may
  join it from the circle (0016 allows a circle member to take part). Inviting them is a later improvement.

### What the creation flow offers
`CommitmentKind` is the short, plain-language list: steps, workouts, distance, exercise minutes, focus time, mindful
minutes, sleep, reading, something else. Each knows its `TrackingRegistry` source (what the metric IS, which decides
the sharing class), an optional automatic description ("Counts your steps by itself."; never the word HealthKit)
and whether it is tick-only. By hand is always available. Competitive lists only kinds that can be ranked.
`CommitmentDraft` holds the choices with defaults (together, steps, four weeks from today, one rest day a week, a
weekly shared target of eight thousand steps per person) so a commitment is a few taps.

### The tracking link (the seam with the automatic path)
`GroupCommitmentTrackingLink` and `GroupCommitmentTrackingLinking` (InItCore) say which of the person's own sources
feeds one commitment on this device; `source == nil` means by hand. It is stored per user in a device-local file
(`LocalGroupCommitmentTrackingLinks`: excluded from backup, never synced, removed by the existing `LocalDataWiping`
hook with the other tracking data) and exposed as `AppDependencies.groupTrackingLinks`. The server only ever sees the
derived daily contribution, never the link. Creating a commitment and accepting an invitation set the link (the
chosen automatic source or nil). The file is shared byte for byte with the automatic-path branch so the two merge.

### Manual contributions
A person can always check in by hand: Today's row has a one-tap check (shown when the commitment is counted by hand),
and the commitment screen has the same plus "a different amount". It records the day's target (a plain tick for
personal-only metrics) through `GroupCommitmentRepository.contribute`, which is idempotent per member and day; a later
amount for the same day replaces the earlier one but never lowers a bigger one. When something also counts it
automatically, a hand check-in is still accepted for the same reason.

## Consequences
- 0021 changes behaviour two older SQL assertions relied on (a member could not create; the owner's later invite
  of an already-invited member returned one). Both assertions were updated, not removed.
- A circle with many members receives that many pending rows per commitment; the cap bounds the worst case.
- Nothing here reads Health or location; the automatic path is separate work.
