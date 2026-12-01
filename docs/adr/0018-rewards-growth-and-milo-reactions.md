# ADR 0018: Rewards are granted by one idempotent service, Milo's growth is derived and never decays, and the server grants only what it can check

**Status:** Accepted · 2026-12-01

## Context
Cosmetics were handed out by three unrelated paths (an achievement's free cosmetic, a costume track's
outfit, a seasonal "wear it once and keep it"), each writing straight into a set of owned `CosmeticRef`s. There
was no list of what could be earned, no rarity, nothing to say about an item before it was owned, no
"New", no way to tell a quiet backfill from a moment worth announcing, and "Milo's Best Friend" counted
eight owned items because Milo had no level. The server had no inventory at all.

## Decision

### Catalog (InItCore, Foundation only)
- `RewardCatalog.standard` is built from the existing `CosmeticCatalog` (so every outfit, id, track and
  stored look keeps working) plus authored copy. A `RewardDefinition` has a stable id (`slot:item`, the
  same text as `CosmeticRef.description` and `AchievementDefinition.rewardID`), kind, rarity, a `RewardSource`
  (achievement, consistency track, growth milestone, season, campaign), preview copy and requirement text.
- 26 of the 35 achievements now carry a `rewardID` (19 added: every rare, epic and legendary one, plus some
  uncommon and common ones). New
  items: 6 hats, 5 accessories, 2 pairs of shoes, 3 backdrops, 2 decorations (also usable as a circle's pod
  decoration, because `Circle.podDecorationID` draws the same `MiloStyle.Decoration` pieces), 3 faces
  (reusing existing animation states, so no new drawing is needed), and 4 profile frames/banners.
- There is no purchase source. Nothing is granted for opening the app, tapping, or time spent.

### One grant service
`RewardGrantService` turns `RewardGrantEvent`s (achievement unlocked, consistency completed, growth
stage, seasonal pickup) into inventory.
- **Idempotent by grant key** `grant:<rewardID>:<source>`. The inventory refuses a second row for the same
  reward, and its store serialises updates, so replays, concurrent callers and relaunches grant once.
- **Quiet backfill.** History replayed on a new install or after an upgrade (older than the achievement
  celebration window) is recorded as seen and quiet: no "New", no Milo reaction.
- **Legacy ownership** (`AchievementRepository.ownedCosmetics`) is adopted into the inventory as quiet
  `legacy` grants and left untouched; wardrobe grants are mirrored back into it, so every existing reader
  keeps working. The inventory file is new; older files decode with `decodeIfPresent`.
- **Server-checkable sources are not granted on the client's word when a backend exists.** For an achievement
  marked `serverEligible` the grant is recorded only after `claim_reward` answers `granted` or `already`;
  `rejected` or an outage leaves it ungranted and the next reconcile retries. Device-evaluated rewards are
  granted offline regardless and mirrored to the server when it agrees. Without a backend (development) the
  device decides and the grant is unverified.

### Milo's growth
`MiloGrowth.compute(events:unlocks:)` is a pure fold over the achievement ledger's idempotent facts:
distinct completed periods (capped per day), distinct active days, completed challenges, circles joined
(capped), distinct encouraged people per day (capped), and achievements by rarity. Six stages: Seed,
Sprout, Seedling, Sapling, Blooming, Grove.
- **No decay, no punishment.** There is no clock input, so a long quiet gap is the same ledger and the same
  Milo. There is no hunger, sadness or "Milo misses you".
- **Anti-farming.** Everything is distinct (replays and repeated taps add nothing) and every source has a cap.
  Focus minutes, health totals, goals created and challenges merely joined are not sources.
- `MiloGrowthCenter` publishes the stages reached as `milo:growthStage:<n>` events through the existing
  publisher. "Milo's Best Friend" is now version 2: reach the Sapling stage. Version 1's proxy (eight owned
  cosmetics) is retired; anyone who earned it keeps it at version 1 (an unlock is kept at every version).

### Milo's reactions
`MiloMoments.celebrate(_:)` maps a `MiloCelebrationMoment` (commitment completed, 25/50/75/100% progress,
circle challenge completed, achievement earned, cosmetic unlocked, growth stage, welcome back, upcoming
commitment) to a `MiloReaction`. It is pure and advisory (a line, a pose, a haptic, a flourish; no goal,
progress, visibility or inventory access). Copy is encouraging only; `MiloCelebrationCopy.bannedWords`
and a test scan every line for guilt words, and "welcome back" carries no information about the break.
Reactions are posted by the publisher, the grant paths and the growth center into `MiloReactionFeed`,
keyed by the real event (a replay adds nothing); screens only read it. Today speaks about everything except
achievements and their items (the celebration overlay already shows those); the Milo tab speaks about all.

### Server (migration 0018)
`reward_definitions` (seeded from the Swift catalog; `RewardSeedTests` pins them), `cosmetic_inventory`
(unique per user and reward and per grant key), `reward_grants` (append-only audit), all own-rows read-only
with no client write privilege. The only write is `claim_reward(reward, grant_key)`, SECURITY DEFINER as
`auth.uid()`: it derives the expected grant key itself, refuses anything but an achievement source, and
requires the caller to hold that achievement in `user_achievements` (and, if the achievement is
server-eligible, to hold a **verified** one). Consistency days and growth come from data that never leaves
the device, so the server has no function that accepts them. The migration also re-seeds the achievement
catalog with the same upsert as 0017 (rewards linked, Best Friend at version 2). Which look a person wears is
already synced by the profile, so there is no separate equipped-look table.

## Consequences
- A device-evaluated achievement's reward is as trustworthy as the unlock the client submitted: the server
  confirms the reward does not exceed what `user_achievements` holds, nothing more. Server-eligible ones are
  verified against circle and challenge data.
- Profile frames and banners are owned and listed in the wardrobe, but the profile screen does not draw them
  yet; the wardrobe says so. Applying them is a later phase.
- Circle decorations: a `decoration` reward is a valid `Circle.podDecorationID` value; the circle editor does
  not offer the person's earned decorations yet (integration point: `PodAssembler` already draws any id).
- "Upcoming commitment" has its moment and copy, tested, but no scheduler posts it yet (reminders are
  delivered by the local notification scheduler, which does not run app code).
- The celebration of a consistency outfit still comes from `RewardCenter`; only its ownership now also lands
  in the inventory.
