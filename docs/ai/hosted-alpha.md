# InIt AI on the hosted backend (friends-only alpha)

Branch `integration/ai-beta`, prepared 2026-12-04. **Nothing in this document has been run against the hosted project
except the read-only checks marked "checked".** Every changing step needs the owner's explicit approval. Decision
record: ADR 0040.

## What the hosted project has (checked, read-only, 2026-12-04)

Project `gsrjkyklwiviisdonncn` (the friends-beta project):

| | State |
|---|---|
| Migrations | 0001–0030, 0032 (notifications session), 0041–0043 and 0045 (beta) applied (per the beta session, 2026-12-05). **0031, 0040, 0044 not applied.** |
| Edge Functions | none |
| Secrets | none |
| `scripts/ai-hosted-setup.sh plan` (staged dry run, 2026-12-05) | would apply exactly 0031, 0040, 0044. The staging copy also carries 0032 (from the notification branch) and 0045, because db push refuses when a hosted version has no local file |

The hosted order is unusual: 0031/0040/0044 will land **after** 0041–0043. That order was tested on a throwaway local
stack (migrations renamed to force it): all migrations apply and **all 30 SQL test files pass**.
That test predates 0032 and 0045 on hosted: **rerun it with both present before `migrate`.**

## Why the gateway stays on Supabase

The gateway is a Supabase Edge Function that verifies the person with Supabase Auth (`/auth/v1/user`), reserves and
settles budget in the same Postgres transaction model as the rest of the data, and calls the database as the person
(row-level security applies). Moving it to Vercel would add a second deployment, a second secret store and a
service-to-service hop with no capability the Edge Function lacks. No concrete reason to move was found; it stays.

Sign-in methods: the gateway accepts any Supabase session (email + password, Google, phone, sign-up confirmation),
because it only asks Supabase Auth who the token belongs to. Nothing in the gateway depends on the provider.

## Environments

| Environment | Where | AI | Data |
|---|---|---|---|
| Development | the owner's Mac: `scripts/ai-dev-backend.sh` (stack `initai-dev`) | Cloudflare, owner's token | synthetic accounts only |
| Alpha | hosted `gsrjkyklwiviisdonncn` | off until approved; then allowlisted testers only | real accounts of invited friends |
| Production | not created | – | – |

The alpha shares the beta's hosted project; AI is separated by the allowlist (migration 0044), the per-person
consent, `AI_ENABLED`, and the database pause. A separate hosted project for AI would cost another free project and
a second set of accounts; not proposed now.

## Controls (all server-side)

| Control | Where | Default |
|---|---|---|
| Global kill switch | `AI_ENABLED` secret (gateway refuses before auth) | `false` |
| Emergency pause, no redeploy | `init_ai.access_policy.paused` | `false` |
| Tester allowlist | `init_ai.testers` + `access_policy.require_allowlist`; checked in `ai_reserve` before any counter or provider call | on, nobody listed |
| Per-tester switch / lower limit | `init_ai.testers.enabled`, `.daily_requests` | on / gateway default |
| Individual consent | `public.ai_settings.external_processing` (owner-only row) | off |
| Per-person requests a day | `AI_USER_DAILY_REQUESTS` | 25 |
| Per-person share of the budget | `AI_USER_DAILY_COST_MICROS` = 11,000 (1,000 neurons, ~11% of the day) | |
| Burst | 6 requests a minute per person | |
| Global daily budget | `AI_FREE_TIER_ONLY=true`: 9,000 of Cloudflare's 10,000 free neurons | |
| Model | `@cf/openai/gpt-oss-20b`, Workers Free plan | |

When the budget is used up or AI is off, the app shows built-in Milo replies; the rest of InIt doesn't depend on AI.
Capacity: about 28 neurons per reply, so roughly 320 replies a day in total; at most ~36 per person a day by budget,
25 by request count.

## Steps (each needs approval)

```bash
cd ~/dev/init-ai-beta
scripts/ai-hosted-setup.sh check            # read-only
scripts/ai-hosted-setup.sh plan             # read-only dry run
scripts/ai-hosted-setup.sh migrate --yes    # 0031, 0040, 0044 (coordinate 0045 with the beta: one push applies all pending)
scripts/ai-hosted-setup.sh secrets --yes    # AI_ENABLED=false; token from supabase/functions/.env, never printed
scripts/ai-hosted-setup.sh gateway-key-sql  # paste the printed SQL (a hash) in the SQL editor
scripts/ai-hosted-setup.sh deploy --yes     # ai-gateway Edge Function
```

Then enrol testers in the SQL editor (they sign up in the app first):

```sql
insert into init_ai.testers (user_id, note)
select id, 'friend: first name' from auth.users where lower(email) = lower('friend@example.com')
on conflict (user_id) do update set enabled = true;
```

Then `scripts/ai-hosted-setup.sh enable --yes`, and build the friends' app with `AI_MODE = gateway` in their
(gitignored) `Config/Secrets.Development.xcconfig`. `AI_DEV_TOOLS` stays unset there (no sample history).

## Monitoring (SQL editor; numbers only, no message text exists anywhere)

```sql
-- Today, everyone: requests and neurons against the 9,000 brake.
select requests, round(cost_micros / 11.0) as neurons from init_ai.global_daily where day = (now() at time zone 'utc')::date;
-- Outcomes today (ok, rejected_*, timeout, quota_exhausted ...), and latency.
select outcome, count(*), percentile_cont(0.5) within group (order by latency_ms) as p50_ms
from public.ai_usage_events where created_at > now() - interval '1 day' group by outcome order by 2 desc;
-- Heaviest testers today (ids only).
select user_id, requests, round(cost_micros / 11.0) as neurons from public.ai_usage_daily
where day = (now() at time zone 'utc')::date order by cost_micros desc limit 10;
```

Function logs (Supabase dashboard → Edge Functions → ai-gateway → Logs) carry event names, task ids, error kinds,
token counts and timings. Never message text, replies, names or goal titles (`deps.log` calls in orchestrator.ts; a
test checks this).

Errors the app receives are codes only (`not_enrolled`, `budget_exhausted`, `timeout`, …). Provider failures retry
at most twice inside the task deadline, then the app answers with built-in Milo and a "Try again" button.

## Rollback

1. Immediate: `update init_ai.access_policy set paused = true;` (SQL editor) or `scripts/ai-hosted-setup.sh disable --yes`.
2. Remove the function: `supabase functions delete ai-gateway --remote=gsrjkyklwiviisdonncn`.
3. Data: AI migrations are additive (own tables, `init_ai` schema, functions). Leaving them in place is harmless with AI
   off. To remove AI data for everyone: `truncate public.ai_memories, public.ai_usage_events, public.ai_usage_daily,
   public.ai_response_cache;` (destructive: needs explicit sign-off). Account deletion already cascades.
4. The app needs no change: with AI off it uses built-in Milo. Builds with `AI_MODE = off` never call the gateway.

Backup before migrating: the beta session's note applies (the CLI schema dump drops the repo's `REVOKE` statements;
restore by rebuilding the schema from migrations and loading data only).

## Before real friends use it

Privacy and provider review (Cloudflare terms for this use, the privacy notice naming the AI provider and what is
sent, age requirements), and the owner's go-ahead for each step above. Until then AI stays off on hosted.
