# InIt AI: architecture

Status: Phases 1-3 of the InIt AI spec are implemented on branch `feature/init-ai-foundation` and verified with
automated tests (see `evaluation-results.md`). AI is **off** everywhere by default. Nothing is deployed.
Decision record: `docs/adr/0033-init-ai-gateway.md`.

## Shape

```
InIt iOS app                      (Milo screen, Today line, AI settings)
   │  AppDependencies.conversationalMilo / ai.dailyCheckIn       InItFeatures
   ▼
GatewayMiloProvider / DailyCheckInService                        InItCore (Foundation only)
   │  1. AISafetyScreen (crisis, medical, unsafe diet: fixed answer, nothing sent)
   │  2. AISettings consent (off → built-in rules)
   │  3. GoalIntentRouter → task (milo.chat | goals.generate | milo.daily_checkin)
   │  4. AIContextBuilder (minimised payload, no ids, no Health, no friends)
   ▼
AIGatewayClient  ── SupabaseAIGateway (Edge Function call with the person's session)   InItSupabase
             └──── MockAIGateway (deterministic, development only)                      InItFixtures
   ▼  HTTPS + user JWT
supabase/functions/ai-gateway (Deno)
   │  kill switch (AI_ENABLED) → JWT verified with Supabase Auth → body size limit
   ▼
orchestrator.ts
   │  request validation + context minimisation (validate.ts) → consent (ai_settings, RLS)
   │  → safety screen (safety.ts) → dedupe by requestId / task cache (ai_response_cache)
   │  → reservation against per-user and global limits (ai_reserve, gateway-only)
   │  → prompt (prompts.ts, versioned) → provider (timeout, 2 tries, fallback model, ≤3 calls)
   │  → output validation (schema, leak/tone/URL checks, goal ceilings) → settlement + usage event (ai_settle)
   ▼
AIProvider ── GeminiProvider (generateContent REST)
           ├── OpenAICompatibleProvider: Cloudflare Workers AI (gpt-oss), Groq, OpenRouter, Ollama (presets)
           └── MockProvider
```

## Where each rule lives

| Concern | Device | Server |
|---|---|---|
| Kill switch | `AI_MODE` build flag (`off` default) | `AI_ENABLED` must be exactly `true` |
| Identity | session JWT only | `verifyUser` via Supabase Auth; body user ids ignored |
| Consent | `AISettings` (off by default) | `ai_settings` row, read under RLS; missing row = no consent |
| Health data | `AIContextBuilder.isEligible` drops Health-fed goals | `health_context` CHECK forces false |
| Safety | `AISafetyScreen` | `safety.ts` (same patterns), output tone/leak checks |
| Context | `AIContextBuilder` | `minimizeContext` allowlist per task, string cleaning, caps |
| Limits / cost | daily check-in cache, in-flight dedupe, failure backoff | `ai_reserve` (per-user requests, burst, spend; global spend), `ai_settle` |
| Goal drafts | `AIGoalDraftValidator` (domain types, TrackingRegistry) | schema + `GOAL_CEILINGS` + unsafe-content check |
| Actions | `AIActionGate` (+ explicit confirmation in the UI) | model can only return JSON fields in the task schema |
| Progress numbers | `ProgressionEngine`, `CommitmentCalendar`, `AdaptiveAccountability` | never computed by the model |

## Fallback

Every failure (offline, timeout, rate limit, budget, quota, kill switch, invalid output, no consent) ends in the
existing deterministic Milo (`RuleBasedMiloProvider`, `MiloMoments`). The reply is labelled ("Built-in reply: …").
Today shows its built-in line first and swaps in an AI line only if a valid one arrives; it never waits.

## Adaptive accountability

`AdaptiveAccountability.analyze` looks at the last four finished periods from `CommitmentCalendar.periods`:
- at most one period met, something done, typical amount below target → **lower** to one step above typical
  (5/week planned, ~2 done → 3);
- every period met and typical ≥ 125% of target → **raise** by one step;
- last two periods empty after earlier activity → **restart** (no target change).
The Milo screen shows the deterministic message with "Change target" / "Not now". The target changes only after
the tap, through `GoalRepository.save`. The numbers are also passed to `milo.chat` as `adjustments` so the model
can mention them; it cannot apply them.

## What is deliberately not built

No vector database, no embeddings, no autonomous agents, no streaming (replies are 1-3 sentences; streaming would add
complexity without perceptible benefit at this length), no tool calling by the model (the model returns typed JSON;
the app decides). Social matching stays deterministic (`GoalMatchingEngine`, ADR 0030). See `development-roadmap.md`.
