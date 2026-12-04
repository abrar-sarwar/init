// One provider for every service that speaks the OpenAI wire format: Cloudflare Workers AI, Groq,
// OpenRouter, a local Ollama, or anything else with `/chat/completions` or `/responses`.
// REST only (no SDK, no new dependency). The key is read server-side and sent as a Bearer header,
// never in a URL.
//
// Checked 2026-12-04 against developers.cloudflare.com/workers-ai (OpenAI compatibility, JSON mode,
// gpt-oss model pages):
// - base URL https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/v1, `Authorization: Bearer`;
// - "/v1/responses is available only for GPT-OSS models", non-streaming only;
// - gpt-oss is NOT in the JSON-mode model list, so Cloudflare defaults to schema-in-prompt output,
//   which validate.ts enforces anyway.
// Groq, OpenRouter and Ollama presets are prepared but have not been called (no credentials here).
import type { AIProvider, FetchLike, JSONSchema, ProviderRequest, ProviderResult } from "../types.ts";
import { ProviderError } from "../types.ts";

export type WireAPI = "chat" | "responses";
/** json_schema: the service enforces the schema. json_object: valid JSON only. prompt: schema in the instructions. */
export type StructuredMode = "json_schema" | "json_object" | "prompt";

export type OpenAICompatibleOptions = {
  /** Recorded with every usage event, e.g. "cloudflare". */
  name: string;
  baseUrl: string;
  /** Empty only for a local server (Ollama). */
  apiKey: string;
  api: WireAPI;
  structured: StructuredMode;
  /** Send a reasoning effort (`reasoning_effort` / `reasoning.effort`). Only for reasoning models that accept it. */
  sendReasoningEffort: boolean;
};

/** Only https, except a server on this machine (local Ollama during development). */
export function checkBaseUrl(url: string): string {
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    throw new Error("AI base URL is not a URL");
  }
  const local = parsed.hostname === "localhost" || parsed.hostname === "127.0.0.1" || parsed.hostname === "host.docker.internal";
  if (parsed.protocol !== "https:" && !(local && parsed.protocol === "http:")) throw new Error("AI base URL must use https");
  if (parsed.search || parsed.username || parsed.password) throw new Error("AI base URL must not carry a query or credentials");
  return url.replace(/\/+$/, "");
}

function schemaInstruction(schema: JSONSchema): string {
  return `\n\nOUTPUT FORMAT: reply with one JSON object and nothing else (no prose, no code fences). It must match this JSON Schema; omit optional fields you don't use:\n${JSON.stringify(schema)}`;
}

/** gpt-oss has low/medium/high; InIt's "minimal" maps to the lowest. */
function effort(_request: ProviderRequest): "low" {
  return "low";
}

function outputBudget(request: ProviderRequest): number {
  return request.maxOutputTokens + (request.reasoningHeadroomTokens ?? 0);
}

export function buildChatBody(request: ProviderRequest, options: OpenAICompatibleOptions): Record<string, unknown> {
  const system = options.structured === "prompt" && request.responseSchema ? request.system + schemaInstruction(request.responseSchema) : request.system;
  const body: Record<string, unknown> = {
    model: request.model,
    messages: [
      { role: "system", content: system },
      ...request.turns.map((t) => ({ role: t.role === "user" ? "user" : "assistant", content: t.text })),
    ],
    max_tokens: outputBudget(request),
    stream: false,
  };
  if (request.responseSchema && options.structured === "json_schema") {
    body.response_format = { type: "json_schema", json_schema: { name: "milo_output", schema: request.responseSchema, strict: false } };
  } else if (request.responseSchema && options.structured === "json_object") {
    body.response_format = { type: "json_object" };
  }
  if (options.sendReasoningEffort) body.reasoning_effort = effort(request);
  return body;
}

export function buildResponsesBody(request: ProviderRequest, options: OpenAICompatibleOptions): Record<string, unknown> {
  const instructions = options.structured === "prompt" && request.responseSchema ? request.system + schemaInstruction(request.responseSchema) : request.system;
  const body: Record<string, unknown> = {
    model: request.model,
    instructions,
    input: request.turns.map((t) => ({ role: t.role === "user" ? "user" : "assistant", content: t.text })),
    max_output_tokens: outputBudget(request),
    stream: false,
    store: false,
  };
  if (request.responseSchema && options.structured === "json_schema") {
    body.text = { format: { type: "json_schema", name: "milo_output", schema: request.responseSchema, strict: false } };
  } else if (request.responseSchema && options.structured === "json_object") {
    body.text = { format: { type: "json_object" } };
  }
  if (options.sendReasoningEffort) body.reasoning = { effort: effort(request) };
  return body;
}

type ChatResponse = {
  model?: string;
  choices?: Array<{ message?: { content?: string | Array<{ type?: string; text?: string }> | null; refusal?: string | null }; finish_reason?: string }>;
  usage?: { prompt_tokens?: number; completion_tokens?: number; completion_tokens_details?: { reasoning_tokens?: number } };
};

type ResponsesResponse = {
  model?: string;
  status?: string;
  incomplete_details?: { reason?: string } | null;
  output_text?: string;
  output?: Array<{ type?: string; content?: Array<{ type?: string; text?: string; refusal?: string }> }>;
  usage?: { input_tokens?: number; output_tokens?: number; output_tokens_details?: { reasoning_tokens?: number } };
};

function parseJSON(raw: string): Record<string, unknown> {
  let body: unknown;
  try {
    body = JSON.parse(raw);
  } catch {
    throw new ProviderError("malformed", "response was not JSON");
  }
  if (!body || typeof body !== "object") throw new ProviderError("malformed", "response was not an object");
  // Cloudflare's native envelope is { result, success, errors }; unwrap it if a gateway returns that.
  const record = body as Record<string, unknown>;
  if (record.result && typeof record.result === "object" && !("choices" in record) && !("output" in record)) {
    return record.result as Record<string, unknown>;
  }
  return record;
}

/** Output tokens in the OpenAI format include reasoning; InIt keeps them apart so nothing is billed twice. */
function split(output: number, reasoning: number) {
  const r = Math.max(0, Math.min(reasoning, output));
  return { outputTokens: output - r, reasoningTokens: r };
}

export function parseChatResponse(raw: string, requestedModel: string): ProviderResult {
  const body = parseJSON(raw) as ChatResponse;
  const choice = body.choices?.[0];
  if (!choice) throw new ProviderError("malformed", "no choices");
  if (choice.finish_reason === "content_filter" || choice.message?.refusal) throw new ProviderError("blocked", "provider refused");
  const content = choice.message?.content;
  // Reasoning (`reasoning_content`, `reasoning`) is never read, shown or stored.
  const text = typeof content === "string" ? content : (content ?? []).filter((p) => p.type === undefined || p.type === "text").map((p) => p.text ?? "").join("");
  if (text.trim() === "") throw new ProviderError("malformed", "empty text");
  const usage = body.usage ?? {};
  return {
    text,
    model: body.model ?? requestedModel,
    finishReason: choice.finish_reason === "length" ? "length" : choice.finish_reason === "stop" || !choice.finish_reason ? "stop" : "other",
    usage: { inputTokens: usage.prompt_tokens ?? 0, ...split(usage.completion_tokens ?? 0, usage.completion_tokens_details?.reasoning_tokens ?? 0) },
  };
}

export function parseResponsesResponse(raw: string, requestedModel: string): ProviderResult {
  const body = parseJSON(raw) as ResponsesResponse;
  const parts = (body.output ?? []).filter((item) => item.type === "message").flatMap((item) => item.content ?? []);
  if (parts.some((p) => p.type === "refusal")) throw new ProviderError("blocked", "provider refused");
  const text = parts.filter((p) => p.type === "output_text").map((p) => p.text ?? "").join("") || (body.output_text ?? "");
  const usage = body.usage ?? {};
  const truncated = body.status === "incomplete" && body.incomplete_details?.reason === "max_output_tokens";
  if (body.status === "incomplete" && body.incomplete_details?.reason === "content_filter") throw new ProviderError("blocked", "provider filtered");
  if (text.trim() === "") throw new ProviderError("malformed", truncated ? "ran out of tokens while reasoning" : "empty text");
  return {
    text,
    model: body.model ?? requestedModel,
    finishReason: truncated ? "length" : "stop",
    usage: { inputTokens: usage.input_tokens ?? 0, ...split(usage.output_tokens ?? 0, usage.output_tokens_details?.reasoning_tokens ?? 0) },
  };
}

/** Maps an HTTP failure to a provider-neutral error. The body is inspected, never logged (it can echo the prompt). */
export function classifyFailure(status: number, body: string): ProviderError {
  // Cloudflare's free daily allocation ("neurons"), or an account/credit cap elsewhere: no point retrying today.
  const exhausted = /neuron|daily (free )?allocation|quota|insufficient (credits|balance)|credits|billing|upgrade/i.test(body) &&
    !/per minute|per_minute|rate limit|try again in/i.test(body);
  if ((status === 429 || status === 402 || status === 403) && exhausted) return new ProviderError("quota_exhausted", "provider allowance used up", status);
  if (status === 429) return new ProviderError("rate_limited", "provider throttled the request", status);
  if (status === 400 || status === 404 || status === 422) return new ProviderError("invalid_request", "provider rejected the request", status);
  if (status === 401 || status === 403) return new ProviderError("invalid_request", "provider rejected the credentials", status);
  return new ProviderError("unavailable", "provider unavailable", status);
}

export class OpenAICompatibleProvider implements AIProvider {
  readonly name: string;
  readonly capabilities;
  private readonly options: OpenAICompatibleOptions;
  private readonly fetcher: FetchLike;

  constructor(options: OpenAICompatibleOptions, fetcher: FetchLike) {
    this.options = { ...options, baseUrl: checkBaseUrl(options.baseUrl) };
    this.name = options.name;
    this.capabilities = { structuredOutput: options.structured !== "prompt", streaming: false, toolCalling: false, embeddings: false };
    this.fetcher = fetcher;
  }

  async generate(request: ProviderRequest, signal?: AbortSignal): Promise<ProviderResult> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), request.timeoutMs);
    const onAbort = () => controller.abort();
    signal?.addEventListener("abort", onAbort);
    const { api, apiKey, baseUrl } = this.options;
    const headers: Record<string, string> = { "content-type": "application/json" };
    if (apiKey) headers.authorization = `Bearer ${apiKey}`;
    try {
      const response = await this.fetcher(`${baseUrl}/${api === "chat" ? "chat/completions" : "responses"}`, {
        method: "POST",
        headers,
        body: JSON.stringify(api === "chat" ? buildChatBody(request, this.options) : buildResponsesBody(request, this.options)),
        signal: controller.signal,
      });
      const text = await response.text();
      if (!response.ok) throw classifyFailure(response.status, text);
      return api === "chat" ? parseChatResponse(text, request.model) : parseResponsesResponse(text, request.model);
    } catch (error) {
      if (error instanceof ProviderError) throw error;
      if (controller.signal.aborted) throw new ProviderError("timeout", "provider timed out");
      throw new ProviderError("unavailable", "network failure");
    } finally {
      clearTimeout(timer);
      signal?.removeEventListener("abort", onAbort);
    }
  }
}
