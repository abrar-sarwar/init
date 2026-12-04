# InIt AI: end-to-end verification on the Supabase Edge runtime

Date: 2026-12-04. Branch `feature/init-ai-foundation`. Local stack only, synthetic accounts only, nothing deployed.

## Setup that was used

- A **separate** local Supabase stack (project id `initai-e2e`, ports 56320–56383) created from a copy of this branch's
  `supabase/` directory, so other worktrees' stacks (`innitalpha`, `innit-db-handoff`) were not touched. All 31
  migrations applied cleanly to a fresh database.
- The real Edge runtime (`supabase functions serve ai-gateway`, edge-runtime 1.79.5, Deno 2.1.4) with an env file that
  is never committed. Gateway key: a random value whose SHA-256 was written to `init_ai.gateway_key` with `psql`.
- Provider: Cloudflare Workers AI, `@cf/openai/gpt-oss-20b`, `AI_FREE_TIER_ONLY` on (default).
- The checks use the anon key and each synthetic person's own session. **No service-role key anywhere.**

## Results

`scripts/ai-e2e-local.mjs` (HTTP, three gateway configurations):

| Check | Result |
|---|---|
| No session / forged session refused (401) | pass |
| Consent off → 403 `consent_required`, no usage event (no model call) | pass |
| Consented request answered by Cloudflare through the Edge runtime (≈2 s, 1,126 tokens in, 83 out, 251 µ$ ≈ 23 neurons) | pass |
| Reply contains no number InIt did not send; action returned only as data (`adjust_goal g1 easier`), nothing written | pass |
| `userId` in the body ignored; usage recorded for the session's user | pass |
| Usage events hold no message or reply text | pass |
| Per-user isolation: Bob sees none of Alice's usage; Bob's approved memory is invisible to Alice; Alice cannot plant one in Bob's account (403) | pass |
| Client cannot insert usage events, reset its counters, call `ai_reserve`, or pass a guessed gateway header (all 403) | pass |
| Concurrency (mock provider, limit 3): 10 simultaneous requests → exactly 3 served, database counter 3 (three runs) | pass, **after a fix** (below) |
| Kill switch `AI_ENABLED=false` → 503 `disabled` before authentication | pass |
| Account deletion (`delete_my_account`) → auth user and every `ai_*` row for that person gone (checked with `psql`) | pass |
| No secret value (provider token, account id, gateway key) in any response body or header | pass (the scan first flagged the model name, which is returned on purpose; it now checks only the secret variables and names any match) |

**Bug found and fixed:** under concurrency `ai_reserve` locked the global day row and then the person's row while
`ai_settle` updated them in the opposite order; Postgres detected a deadlock and aborted one request (the person got a
503; spend stayed inside the budget because the reservation was kept). The fix is migration
`0040_ai_settle_lock_order.sql` (0031 is already on main, so it is not edited). Three reruns on the patched function,
then again on a fresh database with 0031 + 0040 (the development backend below): exactly 3 served, no deadlock.

App code path (`Tests/InItCompositionTests/LiveAIGatewayE2ETests.swift`): the app's own `SupabaseAIGateway`,
`SupabaseAISettingsStore`, `GatewayMiloProvider` and `MiloViewModel`, compiled for macOS, against the same stack and
Cloudflare. See the result in `docs/ai/intelligent-actions.md`. This is the iOS client code, but not the iOS UI on a
simulator: the simulator screenshots use the deterministic mock gateway.

Not verified here: a hosted Supabase project, push of secrets, behaviour under real network loss on a phone, and
Cloudflare's exact response when the daily allowance is exhausted.

## Reproduce

```bash
# 1. A separate stack (never the shared ones). From a scratch directory:
supabase init && cp -R ~/dev/init-ai/supabase/{migrations,functions} supabase/
# edit supabase/config.jsonc: project_id "initai-e2e", ports 563xx; then
supabase start
# 2. Gateway key: store only its hash in the database.
KEY=$(openssl rand -hex 32); HASH=$(printf %s "$KEY" | shasum -a 256 | cut -d' ' -f1)
docker exec -i supabase_db_initai-e2e psql -U postgres -c "insert into init_ai.gateway_key (key_hash) values ('$HASH') on conflict (id) do update set key_hash = excluded.key_hash"
# 3. live.env (chmod 600, outside git): AI_ENABLED=true, AI_PROVIDER=cloudflare, CLOUDFLARE_ACCOUNT_ID, CLOUDFLARE_API_TOKEN, AI_GATEWAY_KEY=$KEY
supabase functions serve ai-gateway --env-file live.env
# 4. Checks
E2E_URL=http://127.0.0.1:56321 E2E_ANON_KEY=<anon key from `supabase status`> E2E_SECRETS_FILE=live.env node ~/dev/init-ai/scripts/ai-e2e-local.mjs live
INIT_E2E_URL=http://127.0.0.1:56321 INIT_E2E_ANON_KEY=<same> swift test --package-path Packages/InItKit --filter LiveAIGatewayE2E
# 5. Afterwards
supabase stop --no-backup
```

## Physical iPhone (development build)

See `docs/ai/iphone-testing.md`: `scripts/ai-dev-backend.sh` runs this same setup as a private development backend
(separate stack `initai-dev`, real Edge runtime, Cloudflare gpt-oss-20b) that your iPhone reaches over your Wi-Fi.
