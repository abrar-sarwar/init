import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { buildGeminiBody, classifyGeminiFailure, GeminiProvider, parseGeminiResponse, supportsThinkingLevel } from "../providers/gemini.ts";
import type { FetchLike, ProviderRequest } from "../types.ts";
import { ProviderError } from "../types.ts";

const request: ProviderRequest = {
  model: "gemini-3.5-flash-lite",
  system: "TASK: milo.chat\nYou are Milo.",
  turns: [{ role: "user", text: "earlier" }, { role: "model", text: "reply" }, { role: "user", text: "now" }],
  maxOutputTokens: 256,
  responseSchema: { type: "object", properties: { reply: { type: "string" } }, required: ["reply"] },
  reasoning: "minimal",
  timeoutMs: 5000,
};

describe("Gemini request formatting", () => {
  it("builds a generateContent body", () => {
    const body = buildGeminiBody(request) as any;
    assert.deepEqual(body.systemInstruction, { parts: [{ text: request.system }] });
    assert.deepEqual(body.contents.map((c: any) => c.role), ["user", "model", "user"]);
    assert.equal(body.generationConfig.maxOutputTokens, 256);
    assert.equal(body.generationConfig.responseMimeType, "application/json");
    assert.deepEqual(body.generationConfig.responseJsonSchema, request.responseSchema);
    assert.deepEqual(body.generationConfig.thinkingConfig, { thinkingLevel: "MINIMAL" });
  });

  it("only sends thinkingLevel to Gemini 3 and later", () => {
    assert.equal(supportsThinkingLevel("gemini-2.5-flash-lite"), false);
    assert.equal(supportsThinkingLevel("gemini-3.1-flash-lite"), true);
    assert.equal(supportsThinkingLevel("gemini-4-hydrogen"), true);
    assert.equal((buildGeminiBody({ ...request, model: "gemini-2.5-flash-lite" }) as any).generationConfig.thinkingConfig, undefined);
  });

  it("sends the key in a header, never the URL", async () => {
    let seen: { url: string; headers: Record<string, string> } | undefined;
    const fetcher: FetchLike = (url, init) => {
      seen = { url, headers: init.headers };
      return Promise.resolve({ ok: true, status: 200, text: () => Promise.resolve(JSON.stringify({ candidates: [{ content: { parts: [{ text: "{}" }] }, finishReason: "STOP" }] })) });
    };
    await new GeminiProvider("test-key-123", fetcher).generate(request);
    assert.ok(seen!.url.endsWith("/models/gemini-3.5-flash-lite:generateContent"));
    assert.ok(!seen!.url.includes("test-key-123"));
    assert.equal(seen!.headers["x-goog-api-key"], "test-key-123");
  });

  it("refuses to start without a key", () => {
    assert.throws(() => new GeminiProvider("", () => Promise.reject(new Error())));
  });
});

describe("Gemini response parsing", () => {
  it("reads text and usage, skipping thought parts", () => {
    const result = parseGeminiResponse(JSON.stringify({
      candidates: [{ content: { parts: [{ text: "thinking...", thought: true }, { text: '{"reply":"hi"}' }] }, finishReason: "STOP" }],
      usageMetadata: { promptTokenCount: 120, candidatesTokenCount: 15, thoughtsTokenCount: 4, totalTokenCount: 139 },
      modelVersion: "gemini-3.5-flash-lite-001",
    }), "gemini-3.5-flash-lite");
    assert.equal(result.text, '{"reply":"hi"}');
    assert.deepEqual(result.usage, { inputTokens: 120, outputTokens: 15, reasoningTokens: 4 });
    assert.equal(result.model, "gemini-3.5-flash-lite-001");
    assert.equal(result.finishReason, "stop");
  });

  it("treats blocks, empty and non-JSON bodies as errors", () => {
    const kind = (raw: string) => {
      try {
        parseGeminiResponse(raw, "m");
        return "none";
      } catch (e) {
        return (e as ProviderError).kind;
      }
    };
    assert.equal(kind(JSON.stringify({ promptFeedback: { blockReason: "SAFETY" } })), "blocked");
    assert.equal(kind(JSON.stringify({ candidates: [{ finishReason: "SAFETY" }] })), "blocked");
    assert.equal(kind(JSON.stringify({ candidates: [{ content: { parts: [] }, finishReason: "STOP" }] })), "malformed");
    assert.equal(kind(JSON.stringify({ candidates: [] })), "malformed");
    assert.equal(kind("<html>"), "malformed");
  });

  it("maps HTTP failures", () => {
    assert.equal(classifyGeminiFailure(429, "Resource has been exhausted (e.g. check quota). Retry in 20s").kind, "rate_limited");
    assert.equal(classifyGeminiFailure(429, "You exceeded your current quota, please check your plan and billing details").kind, "quota_exhausted");
    assert.equal(classifyGeminiFailure(500, "").kind, "unavailable");
    assert.equal(classifyGeminiFailure(503, "").retryable, true);
    assert.equal(classifyGeminiFailure(400, "").retryable, false);
    assert.equal(classifyGeminiFailure(403, "").kind, "invalid_request");
  });

  it("times out", async () => {
    const hanging: FetchLike = (_url, init) =>
      new Promise((_resolve, reject) => init.signal?.addEventListener("abort", () => reject(new Error("aborted"))));
    await assert.rejects(new GeminiProvider("k", hanging).generate({ ...request, timeoutMs: 20 }), (e: ProviderError) => e.kind === "timeout");
  });

  it("can be cancelled by the caller", async () => {
    const hanging: FetchLike = (_url, init) =>
      new Promise((_resolve, reject) => init.signal?.addEventListener("abort", () => reject(new Error("aborted"))));
    const controller = new AbortController();
    const pending = new GeminiProvider("k", hanging).generate(request, controller.signal);
    controller.abort();
    await assert.rejects(pending, (e: ProviderError) => e.kind === "timeout");
  });
});
