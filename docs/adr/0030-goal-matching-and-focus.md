# 0030 — Goal matching and Focus Mode 2.0 are built on what already exists

Status: accepted. Migration 0030 is written and tested locally; it is not applied to any hosted project.

## Context
Friends and circle-mates often work toward related things. People also want a better place to focus, alone or together.
InIt already has: group commitments (0016), the achievement engine (0017), shared focus rooms with server-stamped events (0011),
a timestamp-based goal timer, Wrapped, and pods that draw real members under privacy rules.

## Decisions
**Matching is lexical first, with a hook for models.** `ActivityTaxonomy` (domain, family, leaf concepts and aliases) feeds
`GoalFeatureExtractor`; `GoalMatchingEngine` classes a pair as identical, compatible or related and scores it. Identical needs
both sizes known and close, so nobody is told their target matches by accident. Only compatible-or-better matches at
score 0.6 or more are suggested; related ones are never offered, only counted as common ground. `SemanticSimilarityProviding`
lets an embedding model raise a score later, but a model alone can never clear the suggestion threshold. It needs no paid API.

**What other people can learn is derived, and needs explicit consent.** A goal publishes a `DiscoverableGoalSignal` only when
`Goal.matchingConsent == .allowed`. A signal is the area, generic concepts and rough sizes. It is never the title,
description, unit label or progress. Sensitive goals (money, recovery, wellness, habits, sleep, anything body-related) default off and,
if turned on, publish the area only. The server enforces this (`goal_signals`, RLS for friends and circle-mates, blocks respected).

**A match leads to a group commitment, not a copy of a goal.** The person's own goal stays the source of truth. A shared
commitment is created through the existing repository, invites are idempotent, and each member's contributions come from
their own goals, so the same Health activity is never counted twice. Competitive mode is refused for sensitive metrics.

**Focus is a pure clock plus a controller.** `FocusClock` derives phase, remaining time and focus seconds from a steady and a wall
timestamp, so backgrounding, force quit, restart and clock changes cannot add or remove time. `FocusSessionController` saves it on
every change, mirrors pauses and leave to a shared room (server clock), carries on alone if the room cannot be reached, and writes
progress once per session with the same ids the timer already used. Focus events use the progress entry's session id, so the
engine counts the minutes once.

**Rewards use the achievement engine.** Nine definitions (personal and shared) with new counters. Environments unlock from
them and are never taken back. Nothing is lost for missing a session.

**Honesty rules.** Status in a room is what people chose to show: InIt never claims to know whether someone is concentrating.
Ambient audio is generated on the device and never starts by itself. Café and forest recordings would need licensed audio and are
not offered. InIt does not block other apps: no Screen Time entitlement is implemented.

## Consequences
Hosted rollout needs approval of 0030. A Supabase `GoalDiscoveryRepository` (read `goal_signals`, write the person's own) still has to
be written; until then signals live in memory, so matching works in previews and tests but finds nobody on a real device.
Live Activities, widgets and a Focus deep-link scheme need a widget extension target and entitlements that this repository does not have yet.
