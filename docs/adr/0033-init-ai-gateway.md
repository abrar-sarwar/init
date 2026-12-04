# 0033 — InIt AI goes through one authenticated, model-agnostic gateway, off by default

Status: accepted for development. Migration 0031 is written and tested locally; it is not applied to any hosted project.
The gateway is not deployed. Live Gemini has not been called (no key in this environment).

## Context
Milo answered with deterministic rules (`RuleBasedMiloProvider`). The InIt AI spec asks for personalised replies, natural-language
goal creation, a daily check-in and adaptive accountability, starting with Gemini but replaceable, with strict privacy, cost and
safety controls, and without making the app depend on a model.

## Decisions
**One gateway, the model behind an interface.** The app sends a typed task request (`milo.chat`, `milo.daily_checkin`,
`goals.generate`) to the `ai-gateway` Edge Function with the person's session. The gateway verifies the JWT, checks consent,
minimises context, screens for crisis/medical/unsafe-diet messages, enforces limits, builds a versioned prompt, calls an
`AIProvider` (Gemini by REST, no SDK, so no new dependency), validates the JSON against a per-task schema and records usage.
Provider, model, fallback model, limits and prices are environment configuration. A mock provider makes everything testable.

**No service-role key.** The gateway acts as the caller (user JWT + anon key), so RLS applies to every row it reads or writes.
The two counters a user must not move directly (`ai_reserve`, `ai_settle`) are SECURITY DEFINER functions bound to `auth.uid()`
that also require a gateway header whose hash is stored in `init_ai.gateway_key`. Trade-off: a leaked header lets a signed-in
user inflate counters, never read data.

**The model never acts.** It returns text and, for goal drafts, typed fields. The app validates drafts against the domain
(`AIGoalDraftValidator`, `TrackingRegistry`) and creates goals only through the existing editor/repository after confirmation.
Progress, streaks and adaptive targets are computed deterministically (`AdaptiveAccountability`); the model only phrases them.

**Off unless three switches are on.** Build flag `AI_MODE` (`off`), server `AI_ENABLED` (`false`), and the person's consent
(off). Health-derived context is excluded and locked off in the schema. Any failure falls back to built-in Milo, labelled.

**Gemini default is `gemini-3.5-flash-lite`, fallback `gemini-3.1-flash-lite`** (stable, cheapest capable as of 2026-12-03).
The Gemini API terms ("not for consumer use", 18+) block production use in a consumer app without a legal decision; this is
recorded in docs/ai/privacy-and-security.md and is why AI stays off.

## Consequences
New tables `ai_settings`, `ai_memories`, `ai_usage_daily`, `ai_usage_events`, `ai_response_cache` (RLS, cascade on account
deletion) and schema `init_ai`. No new Swift or npm dependency. Details: docs/ai/.

## Amendment (2026-12-04): Cloudflare Workers AI and OpenAI-compatible providers
A second real provider, Cloudflare Workers AI with `@cf/openai/gpt-oss-20b` (120b selectable), goes through the same
`AIProvider` interface as `OpenAICompatibleProvider`, which also prepares Groq, OpenRouter and a local Ollama as
configuration presets. No new dependency; nothing above the provider changed except a reasoning-headroom token
budget (reasoning models think in output tokens) and a free-tier brake that caps the global daily budget at 9,000
of Cloudflare's 10,000 free daily neurons unless `AI_FREE_TIER_ONLY=false`. The default provider stays as configured
(`mock` when unset); which real provider to use in production is open until the live evaluation and legal review
(docs/ai/cloudflare-workers-ai.md).
