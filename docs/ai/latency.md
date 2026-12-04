# Milo AI: where reply time goes

Measured 2026-12-04 on the local development backend (`scripts/ai-dev-backend.sh`, real Edge runtime, Cloudflare
`@cf/openai/gpt-oss-20b`, synthetic account). Tool: `scripts/ai-latency-local.mjs`. Small samples on one evening;
they show the shape, not a guarantee.

## Through the gateway (6 answered requests; the next 6 were stopped by the per-minute limit, as designed)

| Part | p50 | p95 / max |
|---|---|---|
| Client round trip | 1,621 ms | 3,671 ms |
| Network + Edge runtime | 17 ms | 99 ms |
| Database (consent, caches, budget reservation, settlement) | 17 ms | 18 ms |
| **Provider (Cloudflare)** | **1,499 ms** | **3,635 ms** |
| Output checks and grounding | 1 ms | 5 ms |
| Retries | none | |

Output was 62–123 tokens. Cloudflare reported 0 reasoning tokens (tasks ask for minimal/low reasoning).

## Straight to Cloudflare, streamed (8 calls, same model)

| Part | p50 | max |
|---|---|---|
| Time to first token (queueing + prompt processing) | 357 ms | 2,987 ms |
| Generation after the first token | 353 ms | 475 ms |
| Complete | 705 ms | 3,314 ms |

## Conclusion

- Almost all of the time, and all of the variance, is inside the provider before the first token: queueing on
  Cloudflare's shared capacity (free plan), not InIt's gateway, the database, validation or the network.
- Generating the reply itself takes well under half a second, so **streaming would save little**. It would also
  show text before grounding and action checks run on the whole reply, which this phase must not do. Not adopted.
- The earlier 11–14 s replies fit occasional long queue waits. No retry happened in any measured request; the
  gateway retries only on provider errors (at most 3 calls, inside the task deadline).
- GPT-OSS 20B stays the default; 120B was about twice as slow (intelligent-actions.md).

## What changed in the app

- No forced pause: the fixed 350 ms delay before every reply was removed.
- While waiting, Milo shows his thinking animation and dots, and the line changes only with elapsed time:
  "Milo is thinking…", after 4 s "Still thinking…", after 9 s "Taking longer than usual. You can stop and ask
  again." No percentages, no partial text.
- **Stop** cancels the wait and puts the message back in the box to edit or resend. A late answer is dropped.
- Unchanged and verified: one request at a time (send is disabled while waiting), each request has its own id (the
  gateway answers a repeated id from cache instead of calling the model twice), 25 s client timeout above the
  gateway's deadline, "Try again" on retryable failures, built-in Milo when offline, limited or switched off. The
  tab bar and other tabs stay usable while Milo waits.
- The gateway now returns numeric timing (`timing` in the response, and in its log), never content, so slow
  requests can be diagnosed in the alpha.
