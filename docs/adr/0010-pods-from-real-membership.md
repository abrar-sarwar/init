# ADR 0010: Pods are members-only, block-aware and built from real membership

**Status:** Accepted · 2026-11-30

## Context
The redesign draws a circle as a pea pod holding its members' own Milos. That puts one person's
customised character on another person's screen, which nothing did before. A pod must never
become a way to learn who is in a circle you are not part of, to see someone who blocked you, or
to show activity that did not happen.

## Decision
- **One gate.** `PodRoster.access(visibility:viewerIsMember:)` is `.open` only for members, for
  every circle visibility. Everyone else gets a closed pod and the member count, with no member
  data loaded at all. Discoverable circles are still discoverable; their members are not.
- **One assembler.** `PodAssembler` is the only place member looks are gathered for drawing. It
  reads membership from `CircleManaging`, drops anyone in `BlockRepository.hidden(from:)` (blocks
  apply in both directions), seats nobody who set `UserProfile.showsMiloToOthers = false`, and
  loads at most `PodRoster.loadLimit` profiles. A large community is counted from its real size
  ("+264 more"), never padded with invented members.
- **Looks are portable, not trusted.** `CosmeticCatalog.portable(_:)` replaces any id this build
  cannot draw with the slot's default, so an unknown or malformed look cannot break a pod.
- **A pod never restyles its members.** `Circle.podStyleID` / `podDecorationID` colour the pod only.
- **The same rules everywhere another person is drawn.** Challenge participants, leaderboards,
  chat and clips use the same block set; a blocked person keeps their place in a ranking as an
  unnamed member with the default Milo, and their clips and messages are left out.
- **Server contract.** `supabase/migrations/0003_pea_pod_redesign.sql` mirrors this: Milo looks
  stay on the owner-only `profiles` row and out of `public_profiles`; `circle_pod()` returns them
  only to fellow members, across no block, honouring a hidden Milo, capped at the same limit;
  `user_blocks` is readable only by the blocker and the block lookup is not callable by clients.

## Consequences
- Non-members see less than a "public" circle might suggest. That is deliberate: visibility
  governs discovery, membership governs people.
- Share cards carry the sharer's own Milo and totals only, never other members.
- The migration is additive and has not been applied to any database. Run `supabase db reset`
  against a local stack before any hosted push (see `supabase/README.md`).
- `SupabaseSchemaContractTests`, `PodRosterTests` and `PodFeatureTests` pin these rules.
