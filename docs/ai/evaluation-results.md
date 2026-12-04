# InIt AI: evaluation results (2026-12-03)

Everything below ran on the development Mac (Apple silicon, macOS 27, machine load ~60 from other sessions).
**No physical device. No live Gemini call** (no API key in this environment). Synthetic data only.

## Automated tests

| Suite | Command | Result |
|---|---|---|
| Gateway logic (orchestrator, Gemini and OpenAI-compatible/Cloudflare formatting and parsing, presets, free-tier brake end to end, mock, limits, cache, safety, injection) | `node --test supabase/functions/_shared/ai/tests/` | 75 / 75 pass; live suites skipped (no credentials) |
| Milo evaluation cases through the full pipeline (mock provider) | same (`milo-evals.test.ts`) | 13 / 13 pass (structural checks) |
| Swift AI core (`AIFoundationTests`: context, drafts, adaptive accountability, action gate, memory, gateway Milo, daily check-in, 0031 contract) | `make package-test` | 38 / 38 pass |
| Milo screen with AI (`MiloAITests`, mock gateway end to end) | `make package-test` | 9 / 9 pass |
| Supabase wire mapping (`SupabaseAIMappingTests`) | `make package-test` | 3 / 3 pass |
| Migration 0031 on the full chain 0001-0031 (disposable local Postgres 17 container) | `scripts/db-test.sh <container> supabase/tests/ai_foundation.sql` | 22 checks pass |
| Account deletion with 0031 present | `… supabase/tests/account_deletion.sql` | pass |
| Full package | `make package-test` | all AI suites pass; 4 failures, see below |
| Lint | `make lint` | 0 / 643 files need formatting |
| App build, `AI_MODE=mock` | `xcodebuild … -configuration Debug-Development AI_MODE=mock build` | succeeded |
| UI: consent → plain-words goal → proposal → add → on Today (`MiloAIUITests`) | `xcodebuild … AI_MODE=mock -only-testing:InItUITests/MiloAIUITests test` on the simulator "InIt AI Verify" (iPhone 17 Pro, iOS 27.2) | pass |
| UI regression: existing `MiloUITests` in the same build | same | pass |

## Intelligent actions phase (2026-12-04)

110 scenarios, grounding and actions: results, routing decision and capacity in `intelligent-actions.md`; runtime checks
in `e2e-verification.md`. Gateway: 230/230 offline tests.

## Live: Cloudflare Workers AI (2026-12-04, synthetic data)

`AI_EVAL_TARGETS="cloudflare:@cf/openai/gpt-oss-20b,cloudflare:@cf/openai/gpt-oss-120b" node --test …/milo-evals.test.ts`:
20B 12/13 then 13/13; 120B 12/13 twice (the misses were a missing goal draft once on 20B and gateway-rejected
output on 120B, safe by design; targeted re-runs 12/12). Found and fixed a real defect: both models described a
*suggested* target change as already made; prompt `milo.chat.v2` + a new evaluation check, then 0/12. Full table and
recommendation: `cloudflare-workers-ai.md`.

## Failures that are not from this branch

`make package-test` reports 4 failing tests, none in AI code:
- `PodFeatureTests` ×3 ("Members who finished…", "Today's circle moment…", "Today: the week strip, Milo's line…");
- time-lapse "Frame cost and element counts at each milestone" (a timing budget; the machine was heavily loaded).
The three `PodFeatureTests` failures reproduce identically on a clean checkout of `main` 30027c9 (temporary worktree,
`swift test --filter PodFeatureTests`). The frame-cost test is a wall-clock budget, failed in the earlier run as well, and
touches no AI code.

An earlier "baseline" run also showed three Supabase schema contract failures. That run already included the new
migration: the contract test treated the private `init_ai.` schema prefix as a table name. Widening its exclusion
(as it already did for `init_account_deletion.`) fixed them; the contract suite passes.

## Definition-of-done flow (spec §21) with the mock

Covered by `MiloAITests.goalCreation`, `consentFlow`, `offline` and the gateway tests:
1-2 sign in / open Milo: `AppDependencies` with `ai` set; 3 consent: `updateAISettings`; 4 describe a goal;
5 authenticated request: `GatewayMiloProvider` → `AIGatewayClient` (server side: JWT verified, tested in Node);
6 minimal context: `AIContextTests`; 7 provider: mock / Gemini formatting tests; 8 personalised structured answer;
9 validation: schema + `AIGoalDraftValidator`; 10 review: proposal card; 11 confirm: `approve`; 12 created through
`GoalRepository`; 13 the next chat request includes the new goal in context; 14 usage recorded (`ai_settle`, Node
and SQL tests); 15 failures fall back (`offline`, `fallback` parameterised over 9 errors).
Provider replacement: `GatewayMiloProviderTests.replaceable` and the mock/Gemini parity in Node.

The first UI run found a real bug: the UI-test configuration override rebuilt `AppConfiguration` without `aiMode`,
so AI was always off under UI tests. Fixed in `AppContainer.bootstrap`.

## Not verified

- Real Gemini output (no key). Cloudflare gpt-oss was run live; see above.
- Cloudflare's exact allowance-exhausted error body.
- The Edge Function under Deno / `supabase functions serve` (no Deno locally; logic covered in Node).
- Hosted Supabase (0031 not applied, function not deployed: needs approval).
- Physical device.
