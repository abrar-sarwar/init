// Gemini through the Gemini API `models/{model}:generateContent` endpoint (REST, no SDK, so no new
// dependency). Field names checked against https://ai.google.dev/api/generate-content on 2026-12-03.
// The API key is read server-side only and sent in the `x-goog-api-key` header, never in a URL
// (URLs end up in logs).
import type { AIProvider, FetchLike, ProviderRequest, ProviderResult } from "../types.ts";
import { ProviderError } from "../types.ts";

const ENDPOINT = "https://generativelanguage.googleapis.com/v1beta/models";

/** `thinkingConfig.thinkingLevel` exists for Gemini 3 and later; earlier models reject it. */
export function supportsThinkingLevel(model: string): boolean {
  const match = /^gemini-(\d+)/.exec(model);
  return match !== null && Number(match[1]) >= 3;
}

export function buildGeminiBody(request: ProviderRequest): Record<string, unknown> {
  const generationConfig: Record<string, unknown> = { maxOutputTokens: request.maxOutputTokens };
  if (request.responseSchema) {
    generationConfig.responseMimeType = "application/json";
    generationConfig.responseJsonSchema = request.responseSchema;
  }
  if (supportsThinkingLevel(request.model)) {
    generationConfig.thinkingConfig = { thinkingLevel: request.reasoning === "minimal" ? "MINIMAL" : "LOW" };
  }
  return {
    systemInstruction: { parts: [{ text: request.system }] },
    contents: request.turns.map((turn) => ({ role: turn.role, parts: [{ text: turn.text }] })),
    generationConfig,
  };
}

type GeminiResponse = {
  candidates?: Array<{
    content?: { parts?: Array<{ text?: string; thought?: boolean }> };
    finishReason?: string;
  }>;
  promptFeedback?: { blockReason?: string };
  usageMetadata?: {
    promptTokenCount?: number;
    candidatesTokenCount?: number;
    thoughtsTokenCount?: number;
  };
  modelVersion?: string;
};

export function parseGeminiResponse(raw: string, requestedModel: string): ProviderResult {
  let body: GeminiResponse;
  try {
    body = JSON.parse(raw) as GeminiResponse;
  } catch {
    throw new ProviderError("malformed", "response was not JSON");
  }
  if (body.promptFeedback?.blockReason) {
    throw new ProviderError("blocked", `prompt blocked: ${body.promptFeedback.blockReason}`);
  }
  const candidate = body.candidates?.[0];
  if (!candidate) throw new ProviderError("malformed", "no candidates");
  const reason = candidate.finishReason ?? "STOP";
  if (reason === "SAFETY" || reason === "PROHIBITED_CONTENT" || reason === "BLOCKLIST" || reason === "SPII") {
    throw new ProviderError("blocked", `finish reason ${reason}`);
  }
  // Thought summaries are never shown or stored.
  const text = (candidate.content?.parts ?? []).filter((p) => !p.thought).map((p) => p.text ?? "").join("");
  if (text.trim() === "") throw new ProviderError("malformed", "empty text");
  const usage = body.usageMetadata ?? {};
  return {
    text,
    model: body.modelVersion ?? requestedModel,
    finishReason: reason === "STOP" ? "stop" : reason === "MAX_TOKENS" ? "length" : "other",
    usage: {
      inputTokens: usage.promptTokenCount ?? 0,
      outputTokens: usage.candidatesTokenCount ?? 0,
      reasoningTokens: usage.thoughtsTokenCount ?? 0,
    },
  };
}

/** Maps an HTTP failure to a provider-neutral error. The response body is never logged: it can echo the prompt. */
export function classifyGeminiFailure(status: number, body: string): ProviderError {
  if (status === 429) {
    // Gemini says RESOURCE_EXHAUSTED for both per-minute throttling and an exhausted quota/billing cap.
    const quota = /quota|billing/i.test(body) && !/per minute|per_minute|retry/i.test(body);
    return new ProviderError(quota ? "quota_exhausted" : "rate_limited", "provider throttled the request", status);
  }
  if (status === 400 || status === 404) return new ProviderError("invalid_request", "provider rejected the request", status);
  if (status === 401 || status === 403) return new ProviderError("invalid_request", "provider rejected the credentials", status);
  return new ProviderError("unavailable", "provider unavailable", status);
}

export class GeminiProvider implements AIProvider {
  readonly name = "gemini";
  readonly capabilities = { structuredOutput: true, streaming: true, toolCalling: true, embeddings: true };
  private readonly apiKey: string;
  private readonly fetcher: FetchLike;

  constructor(apiKey: string, fetcher: FetchLike) {
    if (!apiKey) throw new Error("GEMINI_API_KEY is not set");
    this.apiKey = apiKey;
    this.fetcher = fetcher;
  }

  async generate(request: ProviderRequest, signal?: AbortSignal): Promise<ProviderResult> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), request.timeoutMs);
    const onAbort = () => controller.abort();
    signal?.addEventListener("abort", onAbort);
    try {
      const response = await this.fetcher(`${ENDPOINT}/${encodeURIComponent(request.model)}:generateContent`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-goog-api-key": this.apiKey },
        body: JSON.stringify(buildGeminiBody(request)),
        signal: controller.signal,
      });
      const text = await response.text();
      if (!response.ok) throw classifyGeminiFailure(response.status, text);
      return parseGeminiResponse(text, request.model);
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
