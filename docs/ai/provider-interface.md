# Provider interface

Two seams make the model replaceable.

## Server: `AIProvider` (`supabase/functions/_shared/ai/types.ts`)

```ts
interface AIProvider {
  readonly name: string;
  readonly capabilities: { structuredOutput; streaming; toolCalling; embeddings };
  generate(request: ProviderRequest, signal?: AbortSignal): Promise<ProviderResult>;
}
```

`ProviderRequest` is vendor-neutral: `model`, `system`, `turns` (user/model), `maxOutputTokens`, optional
`responseSchema` (JSON Schema subset), `reasoning` (`minimal` | `low`) and `timeoutMs`. `ProviderResult` returns
`text`, `usage` (`inputTokens`, `outputTokens`, `reasoningTokens`), the model that answered and a finish reason.
Failures are `ProviderError` with a kind: `timeout`, `rate_limited`, `quota_exhausted`, `unavailable`,
`invalid_request`, `blocked`, `malformed`. The orchestrator retries only `timeout`, `unavailable` and
`rate_limited`, at most three calls per request (two on the primary model, one on `AI_FALLBACK_MODEL`).

Implemented: `GeminiProvider` (REST `generateContent`, no SDK), `OpenAICompatibleProvider` (see below), `MockProvider` (deterministic, with failure modes
for tests: `AI_MOCK_BEHAVIOR=timeout|quota|unavailable|malformed|blocked|injection_echo`).

### OpenAI-compatible services (no new code)

`providers/openai-compatible.ts` speaks both OpenAI wire formats: `/chat/completions` and `/responses`. A preset in
`config.ts` gives each service its base URL, key variable, format and structured-output mode:

| `AI_PROVIDER` | Base URL | Key | Format | Structured output | Status |
|---|---|---|---|---|---|
| `cloudflare` | `api.cloudflare.com/client/v4/accounts/{CLOUDFLARE_ACCOUNT_ID}/ai/v1` | `CLOUDFLARE_API_TOKEN` | responses | prompt (+ validation) | implemented, tested offline; live run pending |
| `groq` | `api.groq.com/openai/v1` | `GROQ_API_KEY` | chat | json_object | prepared |
| `openrouter` | `openrouter.ai/api/v1` | `OPENROUTER_API_KEY` | chat | json_schema | prepared |
| `ollama` | `http://localhost:11434/v1` | none | chat | json_object | prepared; local development only |
| `openai_compatible` | `AI_OPENAI_BASE_URL` | `AI_OPENAI_API_KEY` | `AI_OPENAI_API` | `AI_STRUCTURED_OUTPUT` | any other server |

Every preset can be adjusted with `AI_OPENAI_BASE_URL`, `AI_OPENAI_API`, `AI_STRUCTURED_OUTPUT`,
`AI_SEND_REASONING_EFFORT` and `AI_REASONING_HEADROOM_TOKENS`. Base URLs must be https (plain http only for
localhost) and may not carry credentials or a query. Reasoning content is ignored; usage separates reasoning tokens
so they are billed once. For a "prepared" preset: confirm the service's terms, set `AI_MODEL` and its prices
(`AI_INPUT_PRICE_PER_MTOK_MICROS`, `AI_OUTPUT_PRICE_PER_MTOK_MICROS`; unknown models are priced like the Gemini
default as a deliberate overestimate), then run `milo-evals.test.ts` with `AI_EVAL_TARGETS=<provider>:<model>`.

### Adding a provider with its own API (e.g. Anthropic)

1. Create `supabase/functions/_shared/ai/providers/<name>.ts` implementing `AIProvider`. Map `system` and `turns`
   to the vendor's message format, `responseSchema` to its structured-output option, `reasoning` to its effort
   control (or ignore), usage to `TokenUsage`, and HTTP failures to `ProviderError` kinds. Take `fetch` as a
   `FetchLike` so tests can fake it, and send the key in a header.
2. Add one `case` in `providers/index.ts` reading its key from the environment (`<NAME>_API_KEY`).
3. Add tests like `tests/gemini.test.ts` (request formatting, parsing, error mapping, timeout).
4. Set `AI_PROVIDER=<name>`, `AI_MODEL=…`, price variables (`AI_INPUT_PRICE_PER_MTOK_MICROS`,
   `AI_OUTPUT_PRICE_PER_MTOK_MICROS`) and the key as secrets.

No task, prompt, validation, database, Swift or UI change is needed. Embeddings and streaming are declared as
capabilities but not used by any task yet.

## Device: `AIGatewayClient` (`InItCore/AI/AIGateway.swift`)

```swift
protocol AIGatewayClient: Sendable { func perform(_ request: AIGatewayRequest) async throws -> AIGatewayResponse }
```

`SupabaseAIGateway` calls the Edge Function; `MockAIGateway` answers on the device. Choosing one happens only in
`AppContainer` (`AI_MODE`). Tests `GatewayMiloProviderTests.replaceable` and the Node suite show that swapping the
implementation changes nothing above it.
