# InIt AI: intelligent actions, grounding and personalization

Branch `feature/init-ai-foundation`, 2026-12-04. Decision record: ADR 0038. Production AI stays off (`AI_MODE=off`);
nothing here is deployed.

## What Milo can do now

| Person says | What happens | Model needed? |
|---|---|---|
| "I want to start going to the gym" | goal draft card (existing `goals.generate` path) → **Add this goal** | yes |
| "Five days is too much" | card: Gym, 5 workouts → **3 workouts**, with InIt's reason → **Change to 3 workouts** | no (router), the model may also ask for it |
| "I have an exam tomorrow" | `milo.plan`: a short grounded plan + focus card (25 min) → opens the focus timer | yes for the plan |
| "What did I accomplish this week?" | summary card from InIt's entries and commitment calendar | **no**, answered on the device |
| "I keep forgetting to read" | reminder card (time from "morning/evening" or your preference) → permission → saved on the goal | no |
| "Running with friends" | shared-goal card with how many people you know chose to share something similar → opens shared commitment creation | no; only if you're in a circle |
| "What can you help with?" | list from the capability registry; only what this person can use | **no** |

Every state-changing card waits for a tap and runs through the normal repositories, refuses if the goal changed since
it was shown, and can't be applied twice. "Not now" leaves everything as it was. Built-in Milo (AI off, offline, out of
allowance) offers the same verified cards.

## Numbers (the "5 → 3, never 4 or 6" rule)

- The model never writes a number. It puts `{g1.target}`, `{g1.suggested}` … between its own sentences and the gateway
  replaces each with a whole sentence InIt writes ("InIt suggests 3 workouts a week for Gym, if you'd like to change
  it."), so the unit and grammar around a number are InIt's too. A placeholder inside the model's own sentence removes
  that sentence.
- Sentences with a number the model wrote itself (digits, number words, ordinals, "one more session"), unknown
  placeholders, or claims that something was changed/scheduled/completed are removed; an empty reply is rejected and
  the app uses built-in Milo. The app checks again (`MiloReplyGrounding`).
- Action targets come from `MiloActionPlanner` (AdaptiveAccountability's figure first; 5 → 3), never from the model.
- Phrases like "10 pages pages" or "3 workouts gym sessions" can no longer be produced: the model never writes the
  words next to a number. Units are singular for exactly one ("1 workout a week"), with the same rule in the gateway
  and the app.

Regression tests: `supabase/functions/_shared/ai/tests/grounding.test.ts` (target 5 / suggestion 3 with every way of
writing 4 or 6, number words, claims, unknown placeholders, actions), `Tests/InItCoreTests/MiloActionsTests.swift`,
`Tests/InItFeaturesTests/MiloActionsFlowTests.swift`.

## Personalization

- **Preferences** (Milo's AI settings → "Your preferences"): reminder time, focus length. Set only by the person,
  stored on the device per account, reset any time, wiped with the account.
- **Patterns** ("What Milo has noticed"): computed on the device from the person's own manual check-ins with fixed
  thresholds (e.g. at least 8 check-ins in 28 days, 70% in the evening). Phrased "you seem to…", never as fact; "That's
  right" turns one into a preference, "Not me" dismisses it for good. Health-derived entries are never used. Only the
  pattern kind is sent to the model, labelled "may be wrong; mention only tentatively".
- Nothing sensitive is stored automatically; memories still need explicit approval (ADR 0033).

## Evaluation (synthetic data only)

110 scenarios in `tests/milo-scenarios.test.ts`: 54 scripted (numbers, claims, actions, injection, failures), 10
system, 46 conversations. Offline they run against a scripted provider and always pass (they test the gateway, not the
model). Live runs used the free allowance:

| Run | Pass | Actions right | Needed repair | Rejected (→ built-in Milo) | p50 / p95 latency | Neurons / request |
|---|---|---|---|---|---|---|
| 20B, prompt v2, 76 runs (with repeats) | 64/76 | – | – | 12 (mostly correct facts written as digits) | – | – |
| 20B, prompt v3, 46 conversations | 44/46 | 13/14 | 6/44 | 2 ("g1" named, "six days" in words) | 1.2 s / 3.0 s | 23.6 |
| 20B, prompt v4 (whole-sentence facts), 46 conversations | 42/46 | 13/14 | 10/44 | 3 + 1 not JSON | 1.2 s / 11.7 s | 24.9 |
| 120B, prompt v3, 16-scenario subset | 14/16 | 3/7 | – | 2 | 2.6 s / 7.3 s | 45 |

No live reply displayed a wrong number or a false "done" claim; every failure was a rejection that fell back to
built-in Milo. With v4 no reply contained awkward number phrasing; more sentences were removed than with v3 (the model
still sometimes writes "three workouts" itself, and that sentence goes), so replies are occasionally shorter. One v4
"failure" (conv-19) was the evaluation's own check flagging a correct refusal; the check was corrected. The p95 of
11.7 s came from three slow Cloudflare responses (11–14 s); the app's 25 s timeout falls back to built-in Milo. These are small samples on one day: they show the controls work, not production reliability.

**Routing decision:** 120B costs about twice the neurons, is about twice as slow and chose actions less reliably on
this sample, so `AI_TASK_MODELS` stays empty (everything on 20B). It can be turned on per task without code changes.

## Capacity on the free allowance

About 24 neurons per chat request with 20B. The internal limit of 9,000 neurons a day (below Cloudflare's 10,000)
is roughly 370 requests a day, e.g. about 75 people at 5 requests each. Screen opens never call the model; the weekly
summary and "what can you help with?" never do.

## End-to-end

See `docs/ai/e2e-verification.md`: the real Edge runtime with Cloudflare, the app's own client code, 18/18 HTTP checks,
a deadlock found and fixed, and the account-deletion check.

## Not done / limits

- Chat history lasts for one app run (tab switches keep it; the last 6 turns go to the model); it isn't kept across
  launches. Storing conversations on the device is a separate decision (privacy, deletion) and wasn't built.
- The model sometimes writes a value in words and loses the sentence (a safe failure, but a less useful reply).
- Cloudflare's exact response when the daily allowance runs out wasn't observed.
- The shared-goal card counts people with discoverable similar goals; it doesn't invite anyone (the person does that in
  shared commitment creation, with membership, consent and block rules applied there).
