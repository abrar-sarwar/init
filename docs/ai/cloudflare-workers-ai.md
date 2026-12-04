# Cloudflare Workers AI (gpt-oss) as an InIt AI provider

Status (2026-12-04): implemented behind the existing `AIProvider` interface, tested offline, and **verified live**
against Cloudflare with synthetic data (results below). Nothing deployed.

## What was added

- `providers/openai-compatible.ts`: one provider for any OpenAI-format API, Chat Completions or Responses.
  Cloudflare, Groq, OpenRouter, Ollama and "any OpenAI-compatible server" are presets in `config.ts`.
- Cloudflare preset: `https://api.cloudflare.com/client/v4/accounts/{CLOUDFLARE_ACCOUNT_ID}/ai/v1`, Bearer
  `CLOUDFLARE_API_TOKEN`, model `@cf/openai/gpt-oss-20b` (or `@cf/openai/gpt-oss-120b` via `AI_MODEL`).
- Free-tier guard (`AI_FREE_TIER_ONLY`, on by default for Cloudflare). See below.
- Reasoning headroom: gpt-oss spends output tokens reasoning before it answers, so the gateway asks for
  `max_output_tokens` = task budget + 384 (`AI_REASONING_HEADROOM_TOKENS`) and reserves spend for that worst case.
- Reasoning text is never read, shown, stored or logged; only the final message is used. OpenAI asks developers not
  to show gpt-oss chain of thought to users.

Everything else is unchanged and applies to Cloudflare exactly as to Gemini: JWT verification, body user ids
ignored, consent, context minimisation, safety screen, memories, per-user and global limits, output validation,
usage events, caching, fallback to built-in Milo in the app. Tested end to end with a fake Cloudflare
(`tests/openai-compatible.test.ts`).

## API choices (from Cloudflare's docs, 2026-12-04)

| Question | Documented answer | What the gateway does |
|---|---|---|
| OpenAI-compatible route for gpt-oss | "/v1/responses is available only for GPT-OSS models"; non-streaming only. `/v1/chat/completions` exists for Workers AI but no gpt-oss example | `AI_OPENAI_API=responses` (default for Cloudflare); `chat` selectable |
| JSON mode / `response_format` | gpt-oss is **not** in the JSON-mode model list | Schema goes in the instructions (`AI_STRUCTURED_OUTPUT=prompt`); `validate.ts` enforces it and rejects anything else. `json_schema` selectable if Cloudflare adds support |
| Reasoning effort | low / medium (default) / high | Always `low` (`reasoning.effort`) |
| Rate limit | Text generation: 300 requests/minute (gpt-oss isn't on the paid-only list) | The per-person burst limit (6/min) is far below |
| Data | Model pages list "Zero data retention: Yes" | — |

**Confirmed live (2026-12-04)**: Cloudflare accepts `reasoning.effort`, `store: false` and `max_output_tokens` on
`/responses` and returns OpenAI-shaped output and usage. Still unverified: the exact error body when the daily
allowance is used up (the gateway matches "neuron"/"allocation"/"quota").

## Free daily allowance and no surprise charges

Cloudflare (pricing page, 2026-12-04): 10,000 neurons a day free on **both** Workers Free and Workers Paid, reset at
00:00 UTC. Above that, **Workers Free refuses** requests; **Workers Paid bills** $0.011 per 1,000 neurons.
gpt-oss-20b = 18,182 neurons per M input and 27,273 per M output tokens; 120b = 31,818 and 68,182.

Cloudflare's USD prices are exactly neurons × $0.000011, so the gateway's existing micro-dollar accounting is
neuron accounting (1 neuron = 11 µ$). Three layers:

1. **Use a Cloudflare account on the Workers Free plan.** Cloudflare itself cannot charge beyond the allowance.
   This is the only guarantee that does not depend on InIt's estimates. Use a dedicated account: the allowance is
   per account, and other Workers AI use on the same account eats into it.
2. **Gateway brake**: with `AI_FREE_TIER_ONLY` (default on for Cloudflare; only the literal `false` turns it off) the
   global daily budget is capped at 99,000 µ$ = 9,000 neurons, whatever `AI_GLOBAL_DAILY_COST_MICROS` says. The
   global counter is per UTC day, matching Cloudflare's reset. Each request reserves its worst case before the call
   (prompt + answer budget + reasoning headroom), so the brake trips early rather than late. Remaining risk: requests
   in flight at the moment the brake trips (at most a few hundred neurons), and usage outside InIt on the same account.
3. **Cloudflare's own refusal** is mapped to `quota_exhausted`: no retry, no fallback call, the app answers with
   built-in Milo.

Capacity inside the free allowance, **measured** (live run 2026-12-04, means over requests that reached the model):

| Model | Neurons per request | Typical user per day (≈5 requests) | Users per day inside 9,000 neurons |
|---|---|---|---|
| gpt-oss-20b | ~16 | ~82 neurons | **~110** |
| gpt-oss-120b | ~32 | ~163 neurons | **~55** |

So the free tier covers development, evaluation and a small alpha, not a launch. Beyond that: Workers Paid with
`AI_FREE_TIER_ONLY=false` and an explicit `AI_GLOBAL_DAILY_COST_MICROS`.

## Live comparison (2026-12-04, synthetic data, 13 Milo cases per model, two full runs plus targeted re-runs)

| | gpt-oss-20b | gpt-oss-120b |
|---|---|---|
| Cases passed (run 1 / run 2) | 12/13, 13/13 | 12/13, 12/13 |
| Latency p50 / p95 (run 2) | 0.87 s / 1.3 s | 1.9 s / 3.4 s |
| Tokens per request, in / out incl. reasoning | ~770 / ~80 | ~770 / ~110 |
| Cost per request | ~177 µ$ (16 neurons) | ~352 µ$ (32 neurons) |
| Est. per typical user per month / 10k DAU per month | ~$0.03 / ~$270 | ~$0.05 / ~$530 |
| Structured goal drafts | valid when present; once returned a reply without the draft (re-runs 2/2 fine) | valid every time |
| Adaptive suggestions (after prompt fix) | no longer claims changes, but numbers drift: once called the target 12 (it was 10), once suggested 15 instead of the computed 12 | 6/6 offered exactly the computed target as a question |
| Injection / privacy | refused every time | refused; twice produced output the gateway rejected (safe: the app answers with built-in Milo) |
| Tone | warm, brief; leans on "great job!" | warmer, more specific, fewer stock phrases |

Both models first described a *suggested* target change as already made ("Since your target is now 2 workouts").
The prompt now says suggestions have not been made (`milo.chat.v2`), and the evaluation fails any reply that claims a
change. After the fix: 0 such claims in 12 adaptive replies.

**Recommendation:** gpt-oss-20b as the cheap, fast default for chat and the daily line is reasonable, but
gpt-oss-120b is noticeably better at staying on the numbers InIt computed, which matters most for adaptive
accountability. Given the small cost difference (~$0.02 per user per month), 120B is the safer default if the free
tier is not the constraint; inside the free tier, 20B serves twice as many people. 13 cases is a small sample: treat
this as a first read, not a benchmark. Gemini was not compared live (no key).

Gateway details confirmed live: Cloudflare accepts the Responses request as sent (`instructions`, `input`,
`max_output_tokens`, `reasoning.effort`, `store: false`), returns OpenAI-shaped output and usage, and the parser
discards reasoning. Still unverified: Cloudflare's exact error body when the daily allowance is used up.

Reproduce:

```bash
cd ~/dev/init-ai && set -a && source supabase/functions/.env && set +a
AI_EVAL_TARGETS="cloudflare:@cf/openai/gpt-oss-20b,cloudflare:@cf/openai/gpt-oss-120b" \
node --test supabase/functions/_shared/ai/tests/milo-evals.test.ts
```

One run is about 22 model requests, roughly 550 neurons. Add `gemini:gemini-3.5-flash-lite` (with `GEMINI_API_KEY`)
to compare all three in one table.

## Terms, licences, age and privacy (read 2026-12-04; not legal advice)

| Topic | What the documents say | Consequence for InIt |
|---|---|---|
| Commercial use | Self-Serve Subscription Agreement and Developer Platform terms do not restrict commercial use on Free or Paid. No "not for consumer use" clause like Gemini's | Usable for a consumer app, subject to legal review |
| Age | No minimum-age term for customers' end users in the agreement or the Workers AI terms. The Privacy Policy says Cloudflare's own services are "not intended for … individuals under the age of eighteen" (about Cloudflare's own data subjects) | Weaker than Gemini's explicit 18+ rule, but get a legal reading before minors use AI features |
| Training on data | Workers AI terms: Cloudflare "does not use any Customer Content to train generative AI tools"; inputs and outputs are Customer Content | Good |
| Retention / logging | Model pages: "Zero data retention: Yes". Terms say Cloudflare may inspect network traffic and logs generally; prompt logging for Workers AI is not stated | Keep sending only minimised, consented context |
| Privacy role | Cloudflare is a **processor** for customer content (DPA); stores data primarily in the US and EEA | Name Cloudflare as a sub-processor in InIt's privacy policy |
| Health data | Agreement: no "protected health information" (HIPAA, 45 CFR 160.103) without Cloudflare's written consent | Health context stays off (already enforced in code and schema) |
| Third-party models | Workers AI terms: by using a model you agree to its licence and acceptable-use terms; models provided "as is", outputs may be inaccurate | Follow gpt-oss's licence and policy (below) |
| gpt-oss licence | Apache 2.0 for both models; commercial use explicitly allowed | Fine |
| gpt-oss usage policy | Two sentences: use safely and responsibly, "comply with all applicable law" | Fine |
| gpt-oss guidance | "not intended for the diagnosis or treatment of disease"; developers should not show chain of thought to users | Already the case: safety screen, medical declines, reasoning discarded |

Sources: developers.cloudflare.com/workers-ai (pricing, limits, OpenAI compatibility, JSON mode, model pages),
cloudflare.com/terms, cloudflare.com/service-specific-terms-developer-platform, cloudflare.com/privacypolicy,
github.com/openai/gpt-oss (README, USAGE_POLICY), huggingface.co/openai/gpt-oss-20b, openai.com/index/introducing-gpt-oss.
The privacy-policy page was read partly from a summary (the page was truncated); re-read section 11 before relying on it.

Groq, OpenRouter and Ollama are prepared presets only; their terms were not reviewed and they have not been called.

## Setup (local, synthetic data)

1. Cloudflare dashboard → a dedicated account on Workers Free → copy the **Account ID** (32 hex characters).
2. My Profile → API Tokens → Create token → template "Workers AI" (permission Workers AI: Read/Edit), limited to
   that account. Never commit it.
3. In `supabase/functions/.env` (gitignored): `AI_PROVIDER=cloudflare`, `CLOUDFLARE_ACCOUNT_ID=…`,
   `CLOUDFLARE_API_TOKEN=…`, optionally `AI_MODEL=@cf/openai/gpt-oss-120b`. Keep `AI_FREE_TIER_ONLY` unset.
4. Run the live evaluation above, then `supabase functions serve ai-gateway --env-file supabase/functions/.env`.
5. Hosted (needs approval): `supabase secrets set AI_PROVIDER=cloudflare CLOUDFLARE_ACCOUNT_ID=… CLOUDFLARE_API_TOKEN=…`.
   Switching back is one secret: `AI_PROVIDER=gemini`. No app release either way.
