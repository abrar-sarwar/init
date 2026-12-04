# InIt AI: privacy and security

## Defences by threat

| Threat | Defence | Test |
|---|---|---|
| Provider key exposure | Key only in Edge Function secrets; sent in a header, never a URL; never in app, xcconfig, plist, repo | `gemini.test.ts` "sends the key in a header" |
| Spoofed identity / cross-account access | User from the verified JWT (`/auth/v1/user`); body user ids ignored; DB calls use the caller's JWT so RLS applies; caches keyed per user | `orchestrator.test.ts` "ignores a user id…", "does not hand one user's cached answer…"; `ai_foundation.sql` |
| Unauthorized memory access | `ai_memories` owner-only RLS + owner-change trigger; gateway reads memories itself, never from the body | `ai_foundation.sql`, `MiloMemoryTests.ownership`, "includes approved memories only…" |
| Prompt injection | `<untrusted>` fencing, tag stripping, schema-only output, leak/tone checks, no tools, no write path | "fences untrusted text…", "rejects model output that obeyed an injection", eval "override system instructions" |
| Malformed output / hallucinated structure | JSON schema validation, enum checks, goal ceilings, device-side `AIGoalDraftValidator`; numbers come from `ProgressionEngine` | "rejects malformed output", `AIGoalDraftTests` |
| Unauthorized actions | Model returns data only; `AIActionGate`; explicit confirmation; duplicate guards | `AIActionGateTests`, `MiloAITests.goalCreation` |
| Excessive requests / cost abuse | Per-user daily requests (40), burst (6/min), per-user spend ($0.02/day), global spend ($5/day), request-id dedupe, body ≤16 KB, message ≤800 chars, output token caps, ≤3 provider calls; `ai_reserve`/`ai_settle` callable only with the gateway header | limits tests; `ai_foundation.sql` "ai_reserve refuses a direct call" |
| Sensitive data in logs | Logs carry task ids, outcomes, error kinds and numbers only; provider error bodies never logged; usage rows have no text columns | "never logs message text or user ids"; `ai_foundation.sql` "usage events hold no text columns" |
| Health data disclosure | Health-fed and health-setup goals excluded; `health_context` CHECK false | `AIContextTests.healthExcluded` |
| Crisis / medical / unsafe diet | Deterministic screen on device and server; nothing sent to the provider | safety tests on both sides |
| Gemini outage | Built-in Milo answers, labelled; Today never waits | `MiloAITests.offline`, `GatewayMiloProviderTests.fallback` |

## Consent

Two switches, both off by default, in Milo → ⋯ → Milo's AI settings: "Use InIt AI for Milo" (external processing)
and "Let Milo use saved memories". The screen lists what is sent and never sent. Without the first switch no request
is made; the server independently refuses (`consent_required`) when the `ai_settings` row is missing or off.

## Account deletion

All five AI tables cascade from `auth.users` (covered by `0025`'s `delete_my_account()` path). `init_ai.global_daily`
holds day totals only. Device: the daily check-in cache is cleared by the account wiper; the conversation lives in
memory only. Verified in `supabase/tests/ai_foundation.sql` (and `account_deletion.sql` still passes with 0031).

## Known limitations (be explicit before enabling)

1. **Gemini API terms**: "not for consumer use", users must be 18+, and no service likely to be accessed by under-18s.
   InIt is a consumer app without an age gate. This is a legal blocker for production use of the Gemini API as-is.
   Options: legal review; age gate + paid tier; Vertex AI under Google Cloud terms (also restricts under-18 services);
   or another provider (the interface allows it).
2. **Free tier**: prompts may be used to improve Google products and reviewed by humans. Only paid tier with real data.
3. **App Store**: guideline 5.1.2(i) (disclose and get permission before sharing personal data with third-party AI)
   and 5.1.3 (Health data may not be shared with third parties for non-health purposes). Health context is off for this
   reason. The privacy policy (`web/privacy`) and App Store privacy labels must name the AI provider before launch.
4. **Gateway shared header**: `AI_GATEWAY_KEY` protects `ai_reserve`/`ai_settle`. If it leaked, a signed-in user could
   inflate counters (including the global one) and deny AI to others; it cannot read data or bypass RLS. Rotate by
   updating the secret and the stored hash together.
5. **Global brake granularity**: the reservation is an estimate; settlement corrects it after the call, so concurrent
   requests can overshoot the global cap by up to (concurrency × one request's estimate).
6. **Crisis resources** are generic plus US 988; localisation is not done.
7. **No live Gemini verification yet**: no API key was available in this environment.
8. Not verified on a physical device; the Edge Function was not run under Deno (no Deno locally). Its logic runs in
   Node tests; `index.ts` is thin glue.

9. **Cloudflare Workers AI** (alternative provider, `cloudflare-workers-ai.md`): no consumer-use or explicit 18+
   clause in its terms, no training on customer content, processor role, gpt-oss under Apache 2.0. Requires naming
   Cloudflare as a sub-processor; no PHI without written consent (health context is off). Called live with
   synthetic data only (2026-12-04).
   Groq, OpenRouter and Ollama terms not reviewed.

## Enable checklist (production)

Legal decision on (1); paid tier; privacy policy + App Store labels updated; age gate if required; migration 0031
applied with approval; `AI_GATEWAY_KEY` hash inserted; limits set; live evaluation run passes
(`milo-evals.test.ts`); `AI_ENABLED=true`; watch `init_ai.usage_by_day_and_task` and billing for the first week.
