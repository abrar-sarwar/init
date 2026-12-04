# InIt AI: cost estimates

Calculator: `node scripts/ai-cost-estimate.mjs [--in=0.30 --out=2.50 --adoption=1 --chats=3 --checkins=2 --goals=0.1
--heavyShare=0.2 --heavyChats=40 --cap=0.02]`. Every number below is an assumption you can change there.

## Prices (verified 2026-12-03, Google's pricing page, paid Standard tier, USD per 1M tokens)

| Model | Input | Output (incl. thinking) |
|---|---|---|
| `gemini-3.5-flash-lite` (default) | 0.30 | 2.50 |
| `gemini-3.1-flash-lite` (fallback) | 0.25 | 1.50 |
| `gemini-3.6-flash` / `3.8-flash` | 0.75 → 1.50 from 2027-01-01 | 3.75 → 7.50 from 2027-01-01 |

## Token assumptions per request

Measured prompt sizes (system + context with 5 goals + 2 history turns): chat ≈ 860, check-in ≈ 800, goal draft ≈
770 tokens. The model rounds up for safety: chat 1,200 in / 120 out; check-in 900 / 60; goal draft 900 / 400 (includes
`LOW` thinking). Per request: chat $0.00066, check-in $0.00042, goal draft $0.00127.

## Usage assumptions

Typical person with InIt AI on: 3 chat messages, 2 check-in generations (cache misses after state changes), 0.1 goal
drafts per day → $0.0029/day, **$0.088/month**. Heavy person (stress): 40 chats/day, capped by the $0.02/day per-user
spend limit → **$0.60/month** maximum. 30 days a month.

## Monthly estimates (100% of DAU have AI on)

| DAU | Typical | Stress (20% heavy users at the cap) |
|---|---|---|
| 100 | $9 | $19 |
| 1,000 | $88 | $191 |
| 10,000 | $884 | $1,907 |
| 100,000 | $8,841 | $19,073 |

With 60% adoption (`--adoption=0.6`) multiply by 0.6. On the fallback model alone, about 25% less.
The hard ceiling is the global cap: `AI_GLOBAL_DAILY_COST_MICROS` (default $5/day ≈ $150/month); raise it
deliberately as usage grows. Per-person spend can never exceed `AI_USER_DAILY_COST_MICROS` ($0.02/day ≈ $0.60/month).

## Cloudflare Workers AI (gpt-oss)

Measured live 2026-12-04 (synthetic data; Gemini row is still the estimate above, not measured):

| Model | Per request | Typical user per month | 10k DAU per month | Users per day inside the free 10,000 neurons (brake at 9,000) |
|---|---|---|---|---|
| gemini-3.5-flash-lite (estimate) | ~660 µ$ chat | ~$0.09 | ~$880 | n/a |
| @cf/openai/gpt-oss-20b | ~177 µ$ (16 neurons) | ~$0.03 | ~$270 | ~110 |
| @cf/openai/gpt-oss-120b | ~352 µ$ (32 neurons) | ~$0.05 | ~$530 | ~55 |

Real prompts were ~770 input tokens and gpt-oss used little reasoning at `low` effort, so measured costs are about
half of the `--compare` estimate, which stays deliberately conservative.

Details and the free-tier guard: `cloudflare-workers-ai.md`.

## Not included

Edge Function invocations and database rows (Supabase plan), Google Cloud taxes, retries (at most 3 calls, rare), and
price changes. Free-tier usage is not assumed: it is unsuitable for real user data (`privacy-and-security.md`).
Reconcile against the Google Cloud billing export; the gateway's per-request costs are token-count estimates.

## Levers if costs rise

Fewer check-in regenerations (bucket by day only), shorter base prompt, lower `AI_MAX_OUTPUT_TOKENS`, cheaper
fallback as primary, lower per-user cap, or deterministic answers for common intents (already the case for safety,
memory and adjustments).
