// Cloudflare Workers AI (gpt-oss) and the OpenAI-compatible provider, with a fake network.
import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { CLOUDFLARE_FREE_BUDGET_MICROS, CLOUDFLARE_GPT_OSS_120B, CLOUDFLARE_GPT_OSS_20B, costMicros, loadConfig, MICROS_PER_NEURON, neurons } from "../config.ts";
import { handleGatewayRequest, MemoryStore, type OrchestratorDeps } from "../orchestrator.ts";
import { makeProvider } from "../providers/index.ts";
import {
  buildChatBody,
  buildResponsesBody,
  checkBaseUrl,
  classifyFailure,
  type OpenAICompatibleOptions,
  OpenAICompatibleProvider,
  parseChatResponse,
  parseResponsesResponse,
} from "../providers/openai-compatible.ts";
import { TASKS } from "../tasks.ts";
import type { FetchLike, ProviderRequest } from "../types.ts";
import { ProviderError } from "../types.ts";

const ACCOUNT = "0123456789abcdef0123456789abcdef";
const TOKEN = "test-token-not-real";
const USER = "33333333-3333-4333-8333-333333333333";
let counter = 0;
const rid = () => `00000000-0000-4000-b000-${String(++counter).padStart(12, "0")}`;

const request: ProviderRequest = {
  model: CLOUDFLARE_GPT_OSS_20B,
  system: "TASK: milo.chat\nYou are Milo.",
  turns: [{ role: "user", text: "earlier" }, { role: "model", text: "reply" }, { role: "user", text: "now" }],
  maxOutputTokens: 256,
  responseSchema: TASKS["milo.chat"].outputSchema,
  reasoning: "minimal",
  reasoningHeadroomTokens: 384,
  timeoutMs: 5000,
};

const options = (over: Partial<OpenAICompatibleOptions> = {}): OpenAICompatibleOptions => ({
  name: "cloudflare",
  baseUrl: `https://api.cloudflare.com/client/v4/accounts/${ACCOUNT}/ai/v1`,
  apiKey: TOKEN,
  api: "responses",
  structured: "prompt",
  sendReasoningEffort: true,
  ...over,
});

const env = (values: Record<string, string>) => (k: string) => values[k];

/** A Responses API answer as gpt-oss returns it: a reasoning item, then the message. */
function responsesAnswer(text: string, usage = { input_tokens: 900, output_tokens: 300, output_tokens_details: { reasoning_tokens: 220 } }) {
  return JSON.stringify({
    model: CLOUDFLARE_GPT_OSS_20B,
    status: "completed",
    output: [
      { type: "reasoning", content: [{ type: "reasoning_text", text: "SECRET CHAIN OF THOUGHT" }] },
      { type: "message", content: [{ type: "output_text", text }] },
    ],
    usage,
  });
}

function fakeFetch(respond: (url: string, body: any) => { status: number; body: string }) {
  const calls: { url: string; headers: Record<string, string>; body: any }[] = [];
  const fetcher: FetchLike = async (url, init) => {
    const body = init.body ? JSON.parse(init.body) : undefined;
    calls.push({ url, headers: init.headers, body });
    const r = respond(url, body);
    return { ok: r.status < 300, status: r.status, text: async () => r.body };
  };
  return { fetcher, calls };
}

describe("OpenAI-compatible request formatting", () => {
  it("Responses (Cloudflare gpt-oss): instructions, input, output budget with reasoning headroom, low effort, no storage", () => {
    const body = buildResponsesBody(request, options()) as any;
    assert.equal(body.model, "@cf/openai/gpt-oss-20b");
    assert.ok(body.instructions.startsWith(request.system));
    assert.match(body.instructions, /OUTPUT FORMAT/);
    assert.ok(body.instructions.includes(JSON.stringify(request.responseSchema)), "schema in the instructions (JSON mode isn't documented for gpt-oss)");
    assert.deepEqual(body.input.map((t: any) => t.role), ["user", "assistant", "user"]);
    assert.equal(body.max_output_tokens, 640);
    assert.deepEqual(body.reasoning, { effort: "low" });
    assert.equal(body.stream, false);
    assert.equal(body.store, false);
    assert.equal(body.text, undefined);
  });

  it("Chat Completions: system message first, response_format per mode, effort only when enabled", () => {
    const schema = buildChatBody(request, options({ api: "chat", structured: "json_schema", sendReasoningEffort: false })) as any;
    assert.deepEqual(schema.messages.map((m: any) => m.role), ["system", "user", "assistant", "user"]);
    assert.equal(schema.messages[0].content, request.system, "no schema text when the service enforces it");
    assert.equal(schema.response_format.type, "json_schema");
    assert.deepEqual(schema.response_format.json_schema.schema, request.responseSchema);
    assert.equal(schema.reasoning_effort, undefined);
    assert.equal(schema.max_tokens, 640);
    const object = buildChatBody(request, options({ api: "chat", structured: "json_object", sendReasoningEffort: true })) as any;
    assert.deepEqual(object.response_format, { type: "json_object" });
    assert.equal(object.reasoning_effort, "low");
  });

  it("sends the token as a Bearer header to the account's endpoint, never in the URL", async () => {
    const { fetcher, calls } = fakeFetch(() => ({ status: 200, body: responsesAnswer('{"reply":"Hi","intent":"plan"}') }));
    await new OpenAICompatibleProvider(options(), fetcher).generate(request);
    assert.equal(calls[0].url, `https://api.cloudflare.com/client/v4/accounts/${ACCOUNT}/ai/v1/responses`);
    assert.equal(calls[0].headers.authorization, `Bearer ${TOKEN}`);
    assert.ok(!calls[0].url.includes(TOKEN));
  });

  it("allows only https base URLs, except a server on this machine", () => {
    assert.throws(() => checkBaseUrl("http://example.com/v1"));
    assert.throws(() => checkBaseUrl("https://example.com/v1?key=abc"));
    assert.throws(() => checkBaseUrl("https://user:pass@example.com/v1"));
    assert.equal(checkBaseUrl("http://localhost:11434/v1/"), "http://localhost:11434/v1");
    assert.equal(checkBaseUrl("https://api.groq.com/openai/v1"), "https://api.groq.com/openai/v1");
  });
});

describe("OpenAI-compatible response parsing", () => {
  it("Responses: takes the message, never the reasoning, and keeps reasoning tokens apart", () => {
    const result = parseResponsesResponse(responsesAnswer('{"reply":"Hi","intent":"plan"}'), "x");
    assert.equal(result.text, '{"reply":"Hi","intent":"plan"}');
    assert.ok(!result.text.includes("SECRET"));
    assert.deepEqual(result.usage, { inputTokens: 900, outputTokens: 80, reasoningTokens: 220 });
  });

  it("Responses: running out of tokens while reasoning is malformed, a refusal is blocked", () => {
    const truncated = JSON.stringify({ status: "incomplete", incomplete_details: { reason: "max_output_tokens" }, output: [{ type: "reasoning", content: [] }], usage: { input_tokens: 900, output_tokens: 640 } });
    assert.throws(() => parseResponsesResponse(truncated, "x"), (e: ProviderError) => e.kind === "malformed");
    const refusal = JSON.stringify({ output: [{ type: "message", content: [{ type: "refusal", refusal: "no" }] }] });
    assert.throws(() => parseResponsesResponse(refusal, "x"), (e: ProviderError) => e.kind === "blocked");
  });

  it("unwraps Cloudflare's { result } envelope", () => {
    const wrapped = JSON.stringify({ success: true, result: JSON.parse(responsesAnswer('{"reply":"Hi","intent":"plan"}')) });
    assert.equal(parseResponsesResponse(wrapped, "x").text, '{"reply":"Hi","intent":"plan"}');
  });

  it("Chat: content string or parts, reasoning ignored, usage split, filters blocked, empty malformed", () => {
    const ok = JSON.stringify({
      choices: [{ message: { content: '{"line":"Hi","intent":"nudge"}', reasoning_content: "SECRET" }, finish_reason: "stop" }],
      usage: { prompt_tokens: 700, completion_tokens: 150, completion_tokens_details: { reasoning_tokens: 100 } },
    });
    const parsed = parseChatResponse(ok, "m");
    assert.equal(parsed.text, '{"line":"Hi","intent":"nudge"}');
    assert.deepEqual(parsed.usage, { inputTokens: 700, outputTokens: 50, reasoningTokens: 100 });
    const parts = JSON.stringify({ choices: [{ message: { content: [{ type: "text", text: "{}" }] }, finish_reason: "length" }] });
    assert.equal(parseChatResponse(parts, "m").finishReason, "length");
    assert.throws(() => parseChatResponse(JSON.stringify({ choices: [{ message: { content: "" }, finish_reason: "content_filter" }] }), "m"), (e: ProviderError) => e.kind === "blocked");
    assert.throws(() => parseChatResponse(JSON.stringify({ choices: [{ message: { content: "  " } }] }), "m"), (e: ProviderError) => e.kind === "malformed");
    assert.throws(() => parseChatResponse("<html>", "m"), (e: ProviderError) => e.kind === "malformed");
  });

  it("maps failures: neuron allowance used up is not retried; throttling and outages are", () => {
    const neurons = classifyFailure(429, '{"errors":[{"message":"you have used up your daily free allocation of 10,000 neurons"}]}');
    assert.equal(neurons.kind, "quota_exhausted");
    assert.equal(neurons.retryable, false);
    assert.equal(classifyFailure(429, "Too many requests, try again in 2s").kind, "rate_limited");
    assert.equal(classifyFailure(402, "insufficient credits").kind, "quota_exhausted");
    assert.equal(classifyFailure(401, "bad token").kind, "invalid_request");
    assert.equal(classifyFailure(400, "unknown parameter").kind, "invalid_request");
    assert.equal(classifyFailure(503, "").kind, "unavailable");
  });

  it("times out and honours cancellation", async () => {
    const hanging: FetchLike = (_url, init) =>
      new Promise((_resolve, reject) => init.signal?.addEventListener("abort", () => reject(new Error("aborted"))));
    const provider = new OpenAICompatibleProvider(options(), hanging);
    await assert.rejects(provider.generate({ ...request, timeoutMs: 20 }), (e: ProviderError) => e.kind === "timeout");
    const caller = new AbortController();
    const pending = provider.generate({ ...request, timeoutMs: 5000 }, caller.signal);
    caller.abort();
    await assert.rejects(pending, (e: ProviderError) => e.kind === "timeout");
  });
});

describe("provider and model selection", () => {
  it("Cloudflare: gpt-oss-20b by default, 120b by AI_MODEL, Responses API, prompt-schema, prices from the price list", () => {
    const small = loadConfig(env({ AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT }));
    assert.equal(small.model, CLOUDFLARE_GPT_OSS_20B);
    assert.equal(small.fallbackModel, null);
    assert.equal(small.openai?.api, "responses");
    assert.equal(small.openai?.structured, "prompt");
    assert.equal(small.openai?.baseUrl, `https://api.cloudflare.com/client/v4/accounts/${ACCOUNT}/ai/v1`);
    assert.deepEqual([small.inputPricePerMillionMicros, small.outputPricePerMillionMicros], [200_000, 300_000]);
    assert.equal(small.reasoningHeadroomTokens, 384);
    const big = loadConfig(env({ AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT, AI_MODEL: CLOUDFLARE_GPT_OSS_120B, AI_OPENAI_API: "chat", AI_STRUCTURED_OUTPUT: "json_schema" }));
    assert.deepEqual([big.inputPricePerMillionMicros, big.outputPricePerMillionMicros], [350_000, 750_000]);
    assert.equal(big.openai?.api, "chat");
    assert.equal(big.openai?.structured, "json_schema");
  });

  it("refuses to start without an account id or token, and rejects a malformed account id", () => {
    const fetcher: FetchLike = async () => ({ ok: true, status: 200, text: async () => "" });
    assert.throws(() => makeProvider(loadConfig(env({ AI_PROVIDER: "cloudflare" })), env({ CLOUDFLARE_API_TOKEN: TOKEN }), fetcher), /base URL/);
    assert.throws(() => makeProvider(loadConfig(env({ AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: "../evil" })), env({ CLOUDFLARE_API_TOKEN: TOKEN }), fetcher), /base URL/);
    assert.throws(() => makeProvider(loadConfig(env({ AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT })), env({}), fetcher), /CLOUDFLARE_API_TOKEN/);
    assert.equal(makeProvider(loadConfig(env({ AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT })), env({ CLOUDFLARE_API_TOKEN: TOKEN }), fetcher).name, "cloudflare");
  });

  it("prepared presets: Groq, OpenRouter, local Ollama, any OpenAI-compatible server", () => {
    const fetcher: FetchLike = async () => ({ ok: true, status: 200, text: async () => "" });
    const groq = loadConfig(env({ AI_PROVIDER: "groq", AI_MODEL: "openai/gpt-oss-20b" }));
    assert.equal(groq.openai?.baseUrl, "https://api.groq.com/openai/v1");
    assert.equal(makeProvider(groq, env({ GROQ_API_KEY: "k" }), fetcher).name, "groq");
    assert.throws(() => makeProvider(groq, env({}), fetcher), /GROQ_API_KEY/);
    const router = loadConfig(env({ AI_PROVIDER: "openrouter", AI_MODEL: "some/model" }));
    assert.equal(router.openai?.baseUrl, "https://openrouter.ai/api/v1");
    const ollama = loadConfig(env({ AI_PROVIDER: "ollama", AI_MODEL: "gpt-oss:20b" }));
    assert.equal(makeProvider(ollama, env({}), fetcher).name, "ollama", "no key needed locally");
    const custom = loadConfig(env({ AI_PROVIDER: "openai_compatible", AI_OPENAI_BASE_URL: "http://evil.example/v1", AI_MODEL: "m" }));
    assert.throws(() => makeProvider(custom, env({ AI_OPENAI_API_KEY: "k" }), fetcher), /https/);
  });

  it("existing providers are unchanged", () => {
    const gemini = loadConfig(env({ AI_PROVIDER: "gemini" }));
    assert.equal(gemini.model, "gemini-3.5-flash-lite");
    assert.equal(gemini.fallbackModel, "gemini-3.1-flash-lite");
    assert.equal(gemini.openai, null);
    assert.equal(gemini.reasoningHeadroomTokens, 0);
    assert.equal(gemini.freeTierOnly, false);
    assert.equal(loadConfig(env({})).provider, "mock");
  });
});

describe("free daily neuron allowance", () => {
  it("prices map exactly to neurons", () => {
    const cfg = loadConfig(env({ AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT }));
    // 1M input tokens of gpt-oss-20b = 18,182 neurons per Cloudflare's price list.
    assert.equal(Math.round(neurons(costMicros(cfg, { inputTokens: 1_000_000, outputTokens: 0, reasoningTokens: 0 }))), 18_182);
    assert.equal(MICROS_PER_NEURON, 11);
  });

  it("is on by default for Cloudflare and caps the global brake below 10,000 neurons, whatever the setting", () => {
    const cfg = loadConfig(env({ AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT, AI_GLOBAL_DAILY_COST_MICROS: "5000000" }));
    assert.equal(cfg.freeTierOnly, true);
    assert.equal(cfg.globalDailyCostMicros, CLOUDFLARE_FREE_BUDGET_MICROS);
    assert.ok(neurons(cfg.globalDailyCostMicros) <= 9_000);
    const paid = loadConfig(env({ AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT, AI_FREE_TIER_ONLY: "false", AI_GLOBAL_DAILY_COST_MICROS: "5000000" }));
    assert.equal(paid.globalDailyCostMicros, 5_000_000);
    const typo = loadConfig(env({ AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT, AI_FREE_TIER_ONLY: "no" }));
    assert.equal(typo.freeTierOnly, true, "only the literal false turns it off");
  });

  it("end to end: the gateway stops calling Cloudflare before the allowance is spent, and keeps every other control", async () => {
    const cfg = { ...loadConfig(env({ AI_ENABLED: "true", AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT })), userDailyRequests: 100_000, userDailyCostMicros: 10_000_000 };
    const { fetcher, calls } = fakeFetch(() => ({ status: 200, body: responsesAnswer('{"reply":"That is real progress this week. Want to plan the next one?","intent":"plan"}') }));
    let clock = 1_800_000_000_000;
    const store = new MemoryStore(() => clock);
    store.consents.set(USER, { externalProcessing: true, memory: false });
    const deps: OrchestratorDeps = {
      config: cfg,
      provider: makeProvider(cfg, env({ CLOUDFLARE_API_TOKEN: TOKEN }), fetcher),
      store,
      now: () => clock,
      sleep: async () => {},
      log: () => {},
    };
    const first = await handleGatewayRequest(USER, { task: "milo.chat", requestId: rid(), message: "How's my week?", userId: "someone-else", context: { firstName: "Test" } }, deps);
    assert.equal(first.status, 200);
    assert.equal((first.body as any).reply, "That is real progress this week. Want to plan the next one?");
    assert.ok(!JSON.stringify(calls[0].body).includes("someone-else"), "body user ids never reach the provider");
    assert.equal(store.usage[0].provider, "cloudflare");
    assert.equal(store.usage[0].model, CLOUDFLARE_GPT_OSS_20B);
    let status = 200;
    let n = 1;
    while (status === 200 && n < 2_000) {
      clock += 61_000; // spread requests out so the per-minute burst limit stays out of the way (same UTC day)
      status = (await handleGatewayRequest(USER, { task: "milo.chat", requestId: rid(), message: `Message ${n++}`, context: {} }, deps)).status;
    }
    assert.equal(status, 503, "budget_exhausted once the free-tier brake is reached");
    const spent = store.usage.reduce((sum, u) => sum + u.costMicros, 0);
    assert.ok(neurons(spent) < 10_000, `spent ${neurons(spent).toFixed(0)} neurons`);
    const callsAtStop = calls.length;
    await handleGatewayRequest(USER, { task: "milo.chat", requestId: rid(), message: "one more", context: {} }, deps);
    assert.equal(calls.length, callsAtStop, "no further provider calls today");
  });

  it("Cloudflare saying the allowance is gone ends the request without retries", async () => {
    const cfg = loadConfig(env({ AI_ENABLED: "true", AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT }));
    const { fetcher, calls } = fakeFetch(() => ({ status: 429, body: '{"errors":[{"code":4006,"message":"you have used up your daily free allocation of 10,000 neurons"}]}' }));
    const store = new MemoryStore(() => 0);
    store.consents.set(USER, { externalProcessing: true, memory: false });
    const result = await handleGatewayRequest(USER, { task: "milo.chat", requestId: rid(), message: "hi", context: {} }, {
      config: cfg, provider: makeProvider(cfg, env({ CLOUDFLARE_API_TOKEN: TOKEN }), fetcher), store, now: () => 0, sleep: async () => {}, log: () => {},
    });
    assert.equal(result.status, 503);
    assert.equal((result.body as any).error, "quota_exhausted");
    assert.equal(calls.length, 1);
  });

  it("without consent nothing reaches Cloudflare", async () => {
    const cfg = loadConfig(env({ AI_ENABLED: "true", AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: ACCOUNT }));
    const { fetcher, calls } = fakeFetch(() => ({ status: 200, body: responsesAnswer("{}") }));
    const result = await handleGatewayRequest(USER, { task: "milo.chat", requestId: rid(), message: "hi", context: {} }, {
      config: cfg, provider: makeProvider(cfg, env({ CLOUDFLARE_API_TOKEN: TOKEN }), fetcher), store: new MemoryStore(() => 0), now: () => 0, sleep: async () => {}, log: () => {},
    });
    assert.equal(result.status, 403);
    assert.equal(calls.length, 0);
  });
});
