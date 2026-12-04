// The InIt AI orchestrator: one request, start to finish.
//
//   verified user id ─▶ kill switch ─▶ request validation + context minimisation ─▶ consent
//   ─▶ deterministic safety screen ─▶ dedupe / cache ─▶ rate + budget reservation ─▶ prompt
//   ─▶ provider (timeout, bounded retry, fallback model) ─▶ output validation ─▶ usage settlement ─▶ answer
//
// The orchestrator never sees a user id from the request body; `userId` comes from the verified JWT.
import { type AIConfig, costMicros, modelFor } from "./config.ts";
import { MILO_BASE_PROMPT, MILO_BASE_PROMPT_VERSION, TASK_PROMPTS } from "./prompts.ts";
import { screenMessage } from "./safety.ts";
import type { AIProvider, ChatTurn, ProviderResult } from "./types.ts";
import { ProviderError } from "./types.ts";
import { checkModelOutput, type GatewayRequest, parseGatewayRequest, RequestError } from "./validate.ts";
import { renderContext } from "./context-render.ts";

export type Consent = { externalProcessing: boolean; memory: boolean };

/** `not_enrolled` and `paused` come from the alpha controls (migration 0044), checked before any counter moves. */
export type ReserveOutcome = "ok" | "user_requests" | "user_burst" | "user_budget" | "global_budget" | "not_enrolled" | "paused";

export type UsageRecord = {
  task: string;
  provider: string;
  model: string;
  promptVersion: string;
  outcome: string;
  inputTokens: number;
  outputTokens: number;
  costMicros: number;
  latencyMs: number;
};

/** Persistence the orchestrator needs. Postgres in production (ai-gateway/store.ts), memory in tests. */
export interface AIStore {
  consent(userId: string): Promise<Consent>;
  approvedMemories(userId: string, limit: number): Promise<string[]>;
  reserve(userId: string, estimateMicros: number, config: AIConfig): Promise<ReserveOutcome>;
  settle(userId: string, reservedMicros: number, record: UsageRecord): Promise<void>;
  cacheGet(userId: string, key: string): Promise<GatewaySuccess | null>;
  cachePut(userId: string, key: string, value: GatewaySuccess, ttlSeconds: number): Promise<void>;
}

export type GatewaySuccess = {
  ok: true;
  task: string;
  requestId: string;
  source: "model" | "cache" | "safety";
  reply?: string;
  line?: string;
  intent?: string;
  goal?: Record<string, unknown>;
  /** At most one typed action, already checked against what this person can use (validate.checkAction). */
  action?: { kind: string; goal?: string; option?: string };
  /** How many model sentences grounding removed (numbers or claims InIt could not stand behind). */
  repaired?: number;
  model?: string;
  usage: { inputTokens: number; outputTokens: number; costMicros: number };
  /** Where the time went, in milliseconds. Numbers only, never content (docs/ai/latency.md). */
  timing?: Timing;
};

export type Timing = {
  /** Consent, caches, memories and the budget reservation (database). */
  prepMs: number;
  /** Provider calls including retries and backoff. */
  providerMs: number;
  attempts: number;
  /** Output checks and grounding. */
  checkMs: number;
  /** Usage settlement and caching (database). */
  settleMs: number;
  totalMs: number;
  outputTokens: number;
  reasoningTokens: number;
};

export type GatewayErrorCode =
  | "disabled"
  | "invalid_request"
  | "consent_required"
  | "not_enrolled"
  | "rate_limited"
  | "budget_exhausted"
  | "provider_unavailable"
  | "quota_exhausted"
  | "timeout"
  | "invalid_response";

export type GatewayFailure = { ok: false; error: GatewayErrorCode; retryable: boolean };

export type GatewayResult = { status: number; body: GatewaySuccess | GatewayFailure };

export type OrchestratorDeps = {
  config: AIConfig;
  provider: AIProvider;
  store: AIStore;
  now: () => number;
  sleep: (ms: number) => Promise<void>;
  /** Operational log. Receives only task ids, outcomes, error kinds and numbers: never text or user ids. */
  log: (event: Record<string, string | number | boolean>) => void;
};

const fail = (status: number, error: GatewayErrorCode, retryable = false): GatewayResult => ({
  status,
  body: { ok: false, error, retryable },
});

/** FNV-1a; enough for a per-user cache key (not a security boundary: keys are scoped to the user). */
export function hash(text: string): string {
  let h = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return (h >>> 0).toString(16);
}

export function buildPrompt(request: GatewayRequest, memories: string[]): { system: string; turns: ChatTurn[]; version: string } {
  const task = TASK_PROMPTS[request.task.id];
  const system = `${task.text}\n\n${MILO_BASE_PROMPT}`;
  const turns: ChatTurn[] = request.history.map((h) => ({
    role: h.role === "user" ? "user" : "model",
    text: h.role === "user" ? `<untrusted>${h.text}</untrusted>` : h.text,
  }));
  const contextBlock = renderContext(request.context, memories);
  const ask = request.message
    ? `${contextBlock}\n\nThe person says:\n<untrusted>${request.message}</untrusted>\n\nAnswer with JSON only.`
    : `${contextBlock}\n\nAnswer with JSON only.`;
  turns.push({ role: "user", text: ask });
  return { system, turns, version: `${MILO_BASE_PROMPT_VERSION}+${task.version}` };
}

function estimateMicros(config: AIConfig, promptChars: number, maxOutputTokens: number, model: string): number {
  return costMicros(config, { inputTokens: Math.ceil(promptChars / 4), outputTokens: maxOutputTokens, reasoningTokens: 0 }, model);
}

async function callWithRetry(
  deps: OrchestratorDeps,
  request: Parameters<AIProvider["generate"]>[0],
  deadline: number,
  counter: { attempts: number } = { attempts: 0 },
): Promise<ProviderResult> {
  const models = [request.model, ...(deps.config.fallbackModel ? [deps.config.fallbackModel] : [])];
  let lastError: ProviderError = new ProviderError("unavailable", "no attempt");
  let attempt = 0;
  for (const model of models) {
    // Two tries on the primary model, one on the fallback. Never more than three provider calls.
    const tries = model === request.model ? 2 : 1;
    for (let i = 0; i < tries; i++) {
      const remaining = deadline - deps.now();
      if (remaining < 1_000) throw new ProviderError("timeout", "deadline reached");
      counter.attempts++;
      try {
        return await deps.provider.generate({ ...request, model, timeoutMs: Math.min(request.timeoutMs, remaining) });
      } catch (error) {
        lastError = error instanceof ProviderError ? error : new ProviderError("unavailable", "unexpected provider error");
        deps.log({ event: "provider_error", kind: lastError.kind, attempt, fallback: model !== request.model });
        attempt++;
        if (!lastError.retryable) throw lastError;
        // Exponential backoff with jitter: ~300 ms, then ~600 ms.
        await deps.sleep(300 * 2 ** i + Math.floor(Math.random() * 100));
      }
    }
  }
  throw lastError;
}

export async function handleGatewayRequest(userId: string, rawBody: unknown, deps: OrchestratorDeps): Promise<GatewayResult> {
  const { config, store } = deps;
  if (!config.enabled) return fail(503, "disabled");

  let request: GatewayRequest;
  try {
    request = parseGatewayRequest(rawBody);
  } catch (error) {
    if (error instanceof RequestError) return fail(400, "invalid_request");
    throw error;
  }
  const task = request.task;

  const consent = await store.consent(userId);
  if (!consent.externalProcessing) return fail(403, "consent_required");

  const started = deps.now();
  const emptyUsage = { inputTokens: 0, outputTokens: 0, costMicros: 0 };

  // Deterministic safety screen: crisis, medical and unsafe-diet messages never reach the provider.
  const screened = screenMessage(request.message);
  if (screened) {
    deps.log({ event: "safety_screen", task: task.id, kind: screened.kind });
    return {
      status: 200,
      body: { ok: true, task: task.id, requestId: request.requestId, source: "safety", reply: screened.reply, intent: screened.intent, usage: emptyUsage },
    };
  }

  // A retried request (same requestId) gets the first answer back instead of a second model call.
  const dedupeKey = `req:${request.requestId}`;
  const duplicate = await store.cacheGet(userId, dedupeKey);
  if (duplicate) return { status: 200, body: { ...duplicate, source: "cache" } };

  const cacheKey = task.cacheSeconds > 0 ? `${task.id}:${hash(JSON.stringify(request.context))}` : null;
  if (cacheKey) {
    const cached = await store.cacheGet(userId, cacheKey);
    if (cached) return { status: 200, body: { ...cached, requestId: request.requestId, source: "cache" } };
  }

  const memories = task.allowedContext.includes("memories") && consent.memory ? await store.approvedMemories(userId, 8) : [];
  const prompt = buildPrompt(request, memories);
  const maxOutputTokens = Math.min(task.maxOutputTokens, config.maxOutputTokens);
  const promptChars = prompt.system.length + prompt.turns.reduce((n, t) => n + t.text.length, 0);
  // Reasoning models may spend extra output tokens thinking; the reservation covers the worst case.
  const model = modelFor(config, task.id);
  const reserved = estimateMicros(config, promptChars, maxOutputTokens + config.reasoningHeadroomTokens, model);

  const reservation = await store.reserve(userId, reserved, config);
  if (reservation !== "ok") {
    deps.log({ event: "limited", task: task.id, reason: reservation });
    if (reservation === "not_enrolled") return fail(403, "not_enrolled");
    if (reservation === "paused") return fail(503, "disabled");
    return reservation === "global_budget" ? fail(503, "budget_exhausted") : fail(429, reservation === "user_budget" ? "budget_exhausted" : "rate_limited");
  }

  const record = (outcome: string, result?: ProviderResult): UsageRecord => {
    const usage = result?.usage ?? { inputTokens: 0, outputTokens: 0, reasoningTokens: 0 };
    return {
      task: task.id,
      provider: deps.provider.name,
      model: result?.model ?? model,
      promptVersion: prompt.version,
      outcome,
      inputTokens: usage.inputTokens,
      outputTokens: usage.outputTokens + usage.reasoningTokens,
      // A timed-out call may still have been billed, so it is charged at the estimate.
      costMicros: result ? costMicros(config, usage, model) : outcome === "timeout" ? reserved : 0,
      latencyMs: deps.now() - started,
    };
  };

  const providerStarted = deps.now();
  const prepMs = providerStarted - started;
  const counter = { attempts: 0 };
  let result: ProviderResult;
  try {
    result = await callWithRetry(deps, {
      model,
      system: prompt.system,
      turns: prompt.turns,
      maxOutputTokens,
      responseSchema: task.outputSchema,
      reasoning: task.reasoning,
      reasoningHeadroomTokens: config.reasoningHeadroomTokens,
      timeoutMs: task.timeoutMs,
    }, started + task.timeoutMs + 6_000, counter);
  } catch (error) {
    const kind = error instanceof ProviderError ? error.kind : "unavailable";
    await store.settle(userId, reserved, record(kind));
    deps.log({ event: "failed", task: task.id, kind, ms: deps.now() - started, providerMs: deps.now() - providerStarted, attempts: counter.attempts });
    if (kind === "timeout") return fail(504, "timeout", true);
    if (kind === "quota_exhausted") return fail(503, "quota_exhausted");
    if (kind === "blocked" || kind === "malformed") return fail(502, "invalid_response", true);
    return fail(503, "provider_unavailable", true);
  }

  const providerMs = deps.now() - providerStarted;
  const checkStarted = deps.now();
  const checked = checkModelOutput(result.text, task, request.context);
  const checkMs = deps.now() - checkStarted;
  if (!checked.ok) {
    await store.settle(userId, reserved, record(`rejected_${checked.reason}`, result));
    deps.log({ event: "rejected_output", task: task.id, reason: checked.reason, ms: deps.now() - started, providerMs, attempts: counter.attempts });
    return fail(502, "invalid_response", true);
  }

  const usageRecord = record("ok", result);
  const settleStarted = deps.now();
  await store.settle(userId, reserved, usageRecord);
  const body: GatewaySuccess = {
    ok: true,
    task: task.id,
    requestId: request.requestId,
    source: "model",
    reply: checked.value.reply as string | undefined,
    line: checked.value.line as string | undefined,
    intent: checked.value.intent as string | undefined,
    goal: checked.value.goal as Record<string, unknown> | undefined,
    action: checked.value.action as GatewaySuccess["action"],
    repaired: checked.value.repaired as number | undefined,
    model: result.model,
    usage: { inputTokens: usageRecord.inputTokens, outputTokens: usageRecord.outputTokens, costMicros: usageRecord.costMicros },
  };
  await store.cachePut(userId, dedupeKey, body, 600);
  if (cacheKey) await store.cachePut(userId, cacheKey, body, Math.min(task.cacheSeconds, config.cacheTtlSeconds));
  const timing: Timing = {
    prepMs,
    providerMs,
    attempts: counter.attempts,
    checkMs,
    settleMs: deps.now() - settleStarted,
    totalMs: deps.now() - started,
    outputTokens: result.usage.outputTokens,
    reasoningTokens: result.usage.reasoningTokens,
  };
  deps.log({ event: "ok", task: task.id, in: usageRecord.inputTokens, ...timing });
  return { status: 200, body: { ...body, timing } };
}

// MARK: In-memory store (tests and local development without a database)

export class MemoryStore implements AIStore {
  consents = new Map<string, Consent>();
  memories = new Map<string, string[]>();
  usage: Array<UsageRecord & { userId: string }> = [];
  private day = new Map<string, { requests: number; cost: number; minute: number; minuteCount: number }>();
  private globalCost = 0;
  private cache = new Map<string, { value: GatewaySuccess; expires: number }>();
  private readonly now: () => number;

  constructor(now: () => number = Date.now) {
    this.now = now;
  }

  consent(userId: string): Promise<Consent> {
    return Promise.resolve(this.consents.get(userId) ?? { externalProcessing: false, memory: false });
  }

  approvedMemories(userId: string, limit: number): Promise<string[]> {
    return Promise.resolve((this.memories.get(userId) ?? []).slice(0, limit));
  }

  /** Alpha controls, as migration 0044: `null` = no allowlist. */
  testers: Set<string> | null = null;
  paused = false;

  reserve(userId: string, estimate: number, config: AIConfig): Promise<ReserveOutcome> {
    if (this.paused) return Promise.resolve("paused");
    if (this.testers && !this.testers.has(userId)) return Promise.resolve("not_enrolled");
    const minute = Math.floor(this.now() / 60_000);
    const row = this.day.get(userId) ?? { requests: 0, cost: 0, minute, minuteCount: 0 };
    if (row.minute !== minute) Object.assign(row, { minute, minuteCount: 0 });
    let outcome: ReserveOutcome = "ok";
    if (this.globalCost + estimate > config.globalDailyCostMicros) outcome = "global_budget";
    else if (row.requests >= config.userDailyRequests) outcome = "user_requests";
    else if (row.minuteCount >= 6) outcome = "user_burst";
    else if (row.cost + estimate > config.userDailyCostMicros) outcome = "user_budget";
    if (outcome === "ok") {
      row.requests++;
      row.minuteCount++;
      row.cost += estimate;
      this.globalCost += estimate;
    }
    this.day.set(userId, row);
    return Promise.resolve(outcome);
  }

  settle(userId: string, reserved: number, record: UsageRecord): Promise<void> {
    const row = this.day.get(userId);
    if (row) row.cost += record.costMicros - reserved;
    this.globalCost += record.costMicros - reserved;
    this.usage.push({ ...record, userId });
    return Promise.resolve();
  }

  cacheGet(userId: string, key: string): Promise<GatewaySuccess | null> {
    const hit = this.cache.get(`${userId}|${key}`);
    return Promise.resolve(hit && hit.expires > this.now() ? hit.value : null);
  }

  cachePut(userId: string, key: string, value: GatewaySuccess, ttlSeconds: number): Promise<void> {
    this.cache.set(`${userId}|${key}`, { value, expires: this.now() + ttlSeconds * 1000 });
    return Promise.resolve();
  }

  deleteUser(userId: string): void {
    this.consents.delete(userId);
    this.memories.delete(userId);
    this.usage = this.usage.filter((u) => u.userId !== userId);
    for (const key of [...this.cache.keys()]) if (key.startsWith(`${userId}|`)) this.cache.delete(key);
  }
}
