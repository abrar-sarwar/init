# Gemini setup, local gateway, switches and usage

Nothing here has been done against a hosted project. Every step that deploys or sets hosted secrets needs the
owner's explicit approval (docs/SECURITY.md).

## Model choice (verified 2026-12-03 on Google's model, pricing and deprecation pages)

| Use | Model id | Paid price per 1M tokens (in / out, out includes thinking) | Notes |
|---|---|---|---|
| Default (`AI_MODEL`) | `gemini-3.5-flash-lite` | $0.30 / $2.50 | Stable; thinking defaults to minimal |
| Fallback (`AI_FALLBACK_MODEL`) | `gemini-3.1-flash-lite` | $0.25 / $1.50 | Stable; earliest shutdown 2027-05-07 |
| Not chosen | `gemini-3.6-flash`, `gemini-3.8-flash` | $0.75 / $3.75 until 2026-12-31, then $1.50 / $7.50 | More capable, 2.5-5× the cost |

`gemini-2.5-flash` shut down 2026-12-01. The gateway sends `thinkingConfig.thinkingLevel` (`MINIMAL` for chat and
check-ins, `LOW` for goal drafts) only to Gemini 3+ models. Model ids live only in `config.ts` defaults and the
`AI_MODEL` / `AI_FALLBACK_MODEL` secrets.

**Terms blocker.** The Gemini API terms (effective 2026-03-23) say the API is "for developers building … for
professional or business purposes, not for consumer use", require users to be 18+, and bar clients "directed towards
or … likely to be accessed by individuals under the age of 18". The free (unpaid) tier may use prompts to improve
Google products and allows human review: never send real user data on it. Before real users: get a legal reading on
consumer use, gate on age, use the paid tier (or Vertex AI, whose service terms also restrict under-18 services; not
verified in full), and update the privacy policy. See `privacy-and-security.md`.

## 1. Get a key

Google AI Studio → API keys → create a key in a Google Cloud project **with billing enabled** (paid tier). Restrict
it to the Generative Language API. Never paste it into the repo, an xcconfig, Info.plist or chat.

## 2. Run the gateway locally (no hosted project)

```bash
supabase start                                   # local stack (Docker); prints the local anon key
supabase db reset                                # applies migrations incl. 0031_ai_foundation.sql
cp supabase/functions/.env.example supabase/functions/.env   # gitignored (*.env); edit values
# set AI_GATEWAY_KEY to a long random value, and store its hash for the database:
psql "$(supabase status -o env | grep DB_URL | cut -d= -f2- | tr -d '"')" -c \
  "insert into init_ai.gateway_key (key_hash) values (encode(sha256(convert_to('<same value>','utf8')),'hex'))
   on conflict (id) do update set key_hash = excluded.key_hash;"
supabase functions serve ai-gateway --env-file supabase/functions/.env
```

Start with `AI_PROVIDER=mock`. Switch to `AI_PROVIDER=gemini` and set `GEMINI_API_KEY` to try the real model with
**synthetic accounts only**.

## 3. Enable in a development build

In `Config/Secrets.Development.xcconfig` (gitignored): `AI_MODE = gateway` (or `AI_MODE = mock` to use the
on-device mock with no backend at all). Then `make generate && make build`. In the app: Milo → ⋯ → Milo's AI
settings → "Use InIt AI for Milo".

## 4. Live Gemini test with synthetic data

```bash
GEMINI_API_KEY=… node --test supabase/functions/_shared/ai/tests/live-gemini.test.ts
```

Skipped automatically without the key. It sends only invented content.

## 5. Hosted project (needs approval)

```bash
supabase db push                                   # applies 0031 (approval required)
supabase secrets set AI_ENABLED=false AI_PROVIDER=gemini AI_MODEL=gemini-3.5-flash-lite \
  AI_FALLBACK_MODEL=gemini-3.1-flash-lite GEMINI_API_KEY=… AI_GATEWAY_KEY=…
supabase functions deploy ai-gateway               # keeps verify_jwt on (default)
# insert the gateway key hash as above, with the hosted SQL editor
supabase secrets set AI_ENABLED=true               # only after the checklist in privacy-and-security.md
```

## Switching models, providers and the kill switch

- Model: `supabase secrets set AI_MODEL=<id>` (and the two price variables). No app release.
- Provider: `AI_PROVIDER=mock|gemini|cloudflare` (Groq, OpenRouter, Ollama prepared; `provider-interface.md`,
  `cloudflare-workers-ai.md`).
- Global off: `supabase secrets set AI_ENABLED=false`. Every request returns `disabled` before authentication;
  the app falls back to built-in Milo immediately. Per build: `AI_MODE = off`.
- Limits: `AI_USER_DAILY_REQUESTS` (40), `AI_USER_DAILY_COST_MICROS` (20000 = $0.02),
  `AI_GLOBAL_DAILY_COST_MICROS` (5000000 = $5), `AI_MAX_OUTPUT_TOKENS` (512), burst 6/minute.

## Viewing usage and cost

```sql
select * from init_ai.usage_by_day_and_task order by day desc, cost_usd desc;   -- operator, SQL editor
select * from init_ai.global_daily order by day desc;                           -- spend against the global cap
```

People can read their own rows in `ai_usage_events` and `ai_usage_daily` (RLS). No table stores prompts or replies.
Reconcile with the Google Cloud billing report monthly; the gateway's numbers are estimates from token counts.
