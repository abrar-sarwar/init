# ADR 0024: Frames and banners other people see are backed by something the server verifies

**Status:** Accepted · 2026-12-02 · supersedes the open question in ADR 0020's Consequences

## Context
ADR 0020 drew profile frames and banners and let a person wear them, but all four existed because of Milo's growth. Growth is
worked out on the device (ADR 0018), so the server rightly has no function that accepts it, `set_profile_cosmetics` refused
them, and nobody but the owner ever saw one. The owner's rule: what other people see must appear consistently for authorised
viewers (profile, circle member views) and must not be forgeable, duplicable or trivially earned through self-made groups.

## Decision
- **Growth items stay "Only you see this one".** `RewardDefinition.isShownToOthers` is true only for a source the server can
  check. `RewardCatalog.shareable` (used by `ShareableLookProfileRepository` before anything is sent) drops every other item,
  so they are never sent; the owner still sees them from the device copy.
- **Four verified items (migration 0027):**

  | Reward | Source | Server check |
  |---|---|---|
  | `profileframe:finisher` | personal achievement `challenge-finisher` | server-eligible; `user_achievements.verified`; at least two contributors (0019) |
  | `profilebanner:podpower` | personal achievement `pod-power` | server-eligible; verified; collective challenge with at least two contributors (0019) |
  | `profilebanner:steadyweek` | circle achievement `circle-steady-week` | `claim_circle_member_reward` |
  | `profileframe:steadymonth` | circle achievement `circle-steady-month` | `claim_circle_member_reward` |

  "First Pod" and "Day One Crew" were considered and **not** used: 0019 grants both to anyone who owns a circle, so one person
  alone could earn them in a minute. "Better Together" and "Growing Together" are device-evaluated, so the server cannot confirm
  them.
- **`claim_reward`** keeps all of its 0018/0019 rules. For a frame or banner it additionally requires the achievement to be
  server-eligible (a device-evaluated unlock never earns something others see), and allows the item to come from an
  achievement that already has a different wardrobe `reward_id`. A circle achievement is not in `achievement_definitions`, so
  `claim_reward` rejects it.
- **`claim_circle_member_reward(target_circle, circle_achievement)`** (SECURITY DEFINER, `search_path = ''`, `auth.uid()`,
  revoked from public and anon): the caller must be a current member of the circle (so a left, removed or non-member is
  refused), the circle must hold the achievement in `circle_achievements` (written only by the server's evaluator), and the
  caller must have at least three distinct kept days, on or before the unlock day, in one commitment the 0023 evaluator
  counts. Those days come from `circle_member_days`, which already requires two people with three real days each, a 24 hour
  creation lead and ignores people blocked with the caller (0023's ceiling guard was removed in 0028: nobody is ignored for a large day). The grant key is the one
  `claim_reward` derives, inserted once per (person, reward): a second call, or the same achievement in another circle, is
  `already`.
- **Client:** `RewardSource.circleAchievement`; `RewardGrantService.grantCircleMemberRewards` (server confirms first; a
  refusal or outage grants nothing and the next refresh retries; quiet for old history; without a backend the device decides and
  the grant is unverified). `CircleAchievementCenter.pending()` calls it for every unlock of every circle the person is in,
  so retry needs no extra queue. Personal verified items flow through the existing `achievementUnlocked` path.
- **Honest labels:** the wardrobe's Profile section and the profile sheet share one view model, so both show "Others can see
  this one" or "Only you see this one" on each row, in the preview notice and in the accessibility label.
- **Drawing:** `finisher` (laurel wreath), `steadymonth` (linked leaves and beads), `podpower` (rays over a row of pods),
  `steadyweek` (seven pods for seven days), all from colour tokens, static.

## Consequences
- Residual risk, as in ADR 0023: two accounts held by one person who both keep days in a circle can pass. The cost is
  **elapsed calendar time** (about 8 days for the steady-week banner with two accounts, about 31 for the steady-month frame with
  three), not real activity, because a completed tick with value 0 counts as kept. Accepted product decision: these are rare,
  cosmetic, unsold and unranked. For the two personal ones, 0027 relied on 0019's two-contributor rule, which had no day or
  lead rule (two accounts could pass in minutes through the legacy challenge path, review finding R1-F1); **migration 0028**
  now requires two contributors with contributions on at least three distinct days that began at least 24 hours after the
  challenge was created (about three to four calendar days with two accounts). See docs/SECURITY.md.
- 0028 also limits who sees them: only people **currently** in the shared challenge (left and removed members no longer do), and
  throttles `claim_circle_member_reward` (10 heavy checks an hour per person and circle, then `throttled`).
- Growth frames and banners remain a private keepsake; making them public would need the server to trust growth, which is
  still not decided.
- `claim_circle_member_reward` computes the days on each call; 0028 added an hourly throttle (`circle_reward_claim_runs`).
- Not applied to any hosted database.
