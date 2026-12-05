// Configuration for the AI gateway, read from the function's environment (Supabase secrets).
// Every value has a safe default; AI is OFF unless AI_ENABLED is exactly "true".
import type { StructuredMode, WireAPI } from "./providers/openai-compatible.ts";

export type AIConfig = {
  enabled: boolean;
  /** gemini | cloudflare | groq | openrouter | ollama | openai_compatible | mock */
  provider: string;
  model: string;
  fallbackModel: string | null;
  maxOutputTokens: number;
  /** Extra output budget for models that reason before answering (gpt-oss). Counted in the spend estimate. */
  reasoningHeadroomTokens: number;
  /** Requests one person may make per UTC day, across all tasks. */
  userDailyRequests: number;
  /** Estimated spend one person may cause per UTC day, in micro-dollars (1e-6 USD). */
  userDailyCostMicros: number;
  /** Estimated spend for everyone together per UTC day, in micro-dollars. The global brake. */
  globalDailyCostMicros: number;
  /** Cloudflare only: true keeps the global brake under the free daily neuron allowance. */
  freeTierOnly: boolean;
  /** Price per 1M input / output tokens in micro-dollars, for usage accounting. Keep in step with the provider's price list. */
  inputPricePerMillionMicros: number;
  outputPricePerMillionMicros: number;
  /** Seconds a cached answer (daily check-in) may be reused. */
  cacheTtlSeconds: number;
  mockBehavior: string;
  /**
   * Task-level routing: a task id mapped to another model of the same provider (AI_TASK_MODELS, e.g.
   * "milo.plan=@cf/openai/gpt-oss-120b"). Empty by default: every task uses `model`. One request goes to one
   * model; nothing is sent to two models at once.
   */
  taskModels: Record<string, string>;
  /** OpenAI-compatible providers only. */
  openai: { baseUrl: string; apiKeyEnv: string; api: WireAPI; structured: StructuredMode; sendReasoningEffort: boolean } | null;
};

/** Default model: stable, cheap, low-latency (see docs/ai/gemini-setup.md). Overridden by AI_MODEL. */
export const DEFAULT_GEMINI_MODEL = "gemini-3.5-flash-lite";
export const DEFAULT_GEMINI_FALLBACK = "gemini-3.1-flash-lite";
export const CLOUDFLARE_GPT_OSS_20B = "@cf/openai/gpt-oss-20b";
export const CLOUDFLARE_GPT_OSS_120B = "@cf/openai/gpt-oss-120b";

/**
 * Cloudflare Workers AI, checked 2026-12-04 (developers.cloudflare.com/workers-ai/platform/pricing):
 * 10,000 neurons a day free on both Workers plans, reset 00:00 UTC; above that, Workers Paid bills
 * $0.011 per 1,000 neurons and Workers Free refuses. USD prices there equal neurons × $0.000011, so the
 * gateway's micro-dollar accounting is neuron accounting: 1 neuron = 11 micro-dollars.
 */
export const MICROS_PER_NEURON = 11;
export const CLOUDFLARE_FREE_NEURONS_PER_DAY = 10_000;
/** The free-tier brake stops at 90% of the allowance: estimates settle after the call and requests overlap. */
export const CLOUDFLARE_FREE_BUDGET_MICROS = Math.floor(CLOUDFLARE_FREE_NEURONS_PER_DAY * MICROS_PER_NEURON * 0.9);

/** USD micro-dollars per 1M tokens [input, output], verified on the providers' price pages on the dates noted. */
export const KNOWN_PRICES: Record<string, [number, number]> = {
  "gemini:gemini-3.5-flash-lite": [300_000, 2_500_000], // 2026-12-03, output includes thinking
  "gemini:gemini-3.1-flash-lite": [250_000, 1_500_000], // 2026-12-03
  [`cloudflare:${CLOUDFLARE_GPT_OSS_20B}`]: [200_000, 300_000], // 2026-12-04, 18,182 / 27,273 neurons per M
  [`cloudflare:${CLOUDFLARE_GPT_OSS_120B}`]: [350_000, 750_000], // 2026-12-04, 31,818 / 68,182 neurons per M
};

type OpenAISettings = NonNullable<AIConfig["openai"]>;
type Preset = { model: string; fallback: string; openai: OpenAISettings | null; reasoningHeadroomTokens: number };

/** Base URLs and defaults per provider. Anything here can be overridden with AI_OPENAI_* variables. */
function preset(provider: string, env: (name: string) => string | undefined): Preset | null {
  const openai = (baseUrl: string, apiKeyEnv: string, api: WireAPI, structured: StructuredMode, sendReasoningEffort = false): OpenAISettings => ({
    baseUrl,
    apiKeyEnv,
    api,
    structured,
    sendReasoningEffort,
  });
  switch (provider) {
    case "gemini":
      return { model: DEFAULT_GEMINI_MODEL, fallback: DEFAULT_GEMINI_FALLBACK, openai: null, reasoningHeadroomTokens: 0 };
    case "mock":
      return { model: "mock", fallback: "", openai: null, reasoningHeadroomTokens: 0 };
    case "cloudflare": {
      const account = (env("CLOUDFLARE_ACCOUNT_ID") ?? "").trim();
      const base = /^[0-9a-f]{32}$/i.test(account) ? `https://api.cloudflare.com/client/v4/accounts/${account}/ai/v1` : "";
      // gpt-oss: Responses is the documented OpenAI-compatible route; JSON mode is not documented for it.
      return { model: CLOUDFLARE_GPT_OSS_20B, fallback: "", openai: openai(base, "CLOUDFLARE_API_TOKEN", "responses", "prompt", true), reasoningHeadroomTokens: 384 };
    }
    // Prepared, not yet called with real credentials. Choose AI_MODEL explicitly.
    case "groq":
      return { model: "", fallback: "", openai: openai("https://api.groq.com/openai/v1", "GROQ_API_KEY", "chat", "json_object"), reasoningHeadroomTokens: 0 };
    case "openrouter":
      return { model: "", fallback: "", openai: openai("https://openrouter.ai/api/v1", "OPENROUTER_API_KEY", "chat", "json_schema"), reasoningHeadroomTokens: 0 };
    case "ollama": // local development only: a hosted Edge Function cannot reach your machine
      return { model: "", fallback: "", openai: openai("http://localhost:11434/v1", "", "chat", "json_object"), reasoningHeadroomTokens: 0 };
    case "openai_compatible":
      return { model: "", fallback: "", openai: openai("", "AI_OPENAI_API_KEY", "chat", "prompt"), reasoningHeadroomTokens: 0 };
    default:
      return null;
  }
}

function int(value: string | undefined, fallback: number, min: number, max: number): number {
  const parsed = Number.parseInt(value ?? "", 10);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.min(max, Math.max(min, parsed));
}

function oneOf<T extends string>(value: string | undefined, allowed: readonly T[], fallback: T): T {
  const v = (value ?? "").trim().toLowerCase();
  return (allowed as readonly string[]).includes(v) ? (v as T) : fallback;
}

export function loadConfig(env: (name: string) => string | undefined): AIConfig {
  const provider = (env("AI_PROVIDER") ?? "mock").trim().toLowerCase();
  const defaults = preset(provider, env) ?? { model: "", fallback: "", openai: null, reasoningHeadroomTokens: 0 };
  const model = (env("AI_MODEL") ?? "").trim() || defaults.model || "unset";
  const fallback = (env("AI_FALLBACK_MODEL") ?? "").trim() || defaults.fallback;
  // Unknown models (and the mock, so limits are exercised) are priced like the default Gemini model until
  // AI_*_PRICE_* says otherwise: an overestimate for every model listed here, never free.
  const price = KNOWN_PRICES[`${provider}:${model}`] ?? KNOWN_PRICES["gemini:gemini-3.5-flash-lite"];
  const reasoningOverride = env("AI_SEND_REASONING_EFFORT");
  const openai = defaults.openai && {
    baseUrl: (env("AI_OPENAI_BASE_URL") ?? "").trim() || defaults.openai.baseUrl,
    apiKeyEnv: defaults.openai.apiKeyEnv,
    api: oneOf(env("AI_OPENAI_API"), ["chat", "responses"] as const, defaults.openai.api),
    structured: oneOf(env("AI_STRUCTURED_OUTPUT"), ["json_schema", "json_object", "prompt"] as const, defaults.openai.structured),
    sendReasoningEffort: reasoningOverride === undefined ? defaults.openai.sendReasoningEffort : reasoningOverride === "true",
  };
  // Free-tier guard: on by default for Cloudflare; only the literal "false" turns it off.
  const freeTierOnly = provider === "cloudflare" && env("AI_FREE_TIER_ONLY") !== "false";
  const taskModels: Record<string, string> = {};
  for (const pair of (env("AI_TASK_MODELS") ?? "").split(",")) {
    const [task, routed] = pair.split("=").map((x) => x?.trim() ?? "");
    if (!task || !routed || routed === model) continue;
    // A routed model must have a verified price, or spend accounting would be wrong.
    if (!KNOWN_PRICES[`${provider}:${routed}`]) throw new Error(`AI_TASK_MODELS: no verified price for ${provider}:${routed}`);
    taskModels[task] = routed;
  }
  const globalBudget = int(env("AI_GLOBAL_DAILY_COST_MICROS"), 5_000_000, 0, 10_000_000_000); // $5
  return {
    enabled: env("AI_ENABLED") === "true",
    provider,
    model,
    fallbackModel: fallback && fallback !== model ? fallback : null,
    maxOutputTokens: int(env("AI_MAX_OUTPUT_TOKENS"), 512, 64, 2048),
    reasoningHeadroomTokens: int(env("AI_REASONING_HEADROOM_TOKENS"), defaults.reasoningHeadroomTokens, 0, 4096),
    userDailyRequests: int(env("AI_USER_DAILY_REQUESTS"), 40, 0, 10_000),
    userDailyCostMicros: int(env("AI_USER_DAILY_COST_MICROS"), 20_000, 0, 10_000_000), // $0.02
    globalDailyCostMicros: freeTierOnly ? Math.min(globalBudget, CLOUDFLARE_FREE_BUDGET_MICROS) : globalBudget,
    freeTierOnly,
    inputPricePerMillionMicros: int(env("AI_INPUT_PRICE_PER_MTOK_MICROS"), price[0], 0, 1_000_000_000),
    outputPricePerMillionMicros: int(env("AI_OUTPUT_PRICE_PER_MTOK_MICROS"), price[1], 0, 1_000_000_000),
    cacheTtlSeconds: int(env("AI_CACHE_TTL_SECONDS"), 6 * 3600, 0, 86_400),
    mockBehavior: env("AI_MOCK_BEHAVIOR") ?? "normal",
    taskModels,
    openai,
  };
}

/** The model a task runs on. */
export function modelFor(config: AIConfig, taskId: string): string {
  return config.taskModels[taskId] ?? config.model;
}

/** [input, output] micro-dollars per 1M tokens for a model: routed models use the verified price list. */
export function pricesFor(config: AIConfig, model?: string): [number, number] {
  if (!model || model === config.model) return [config.inputPricePerMillionMicros, config.outputPricePerMillionMicros];
  return KNOWN_PRICES[`${config.provider}:${model}`] ?? [config.inputPricePerMillionMicros, config.outputPricePerMillionMicros];
}

export function costMicros(config: AIConfig, usage: { inputTokens: number; outputTokens: number; reasoningTokens: number }, model?: string): number {
  const [inPrice, outPrice] = pricesFor(config, model);
  const input = (usage.inputTokens * inPrice) / 1_000_000;
  const output = ((usage.outputTokens + usage.reasoningTokens) * outPrice) / 1_000_000;
  return Math.ceil(input + output);
}

/** Cloudflare neurons for a cost in micro-dollars (see MICROS_PER_NEURON). */
export function neurons(micros: number): number {
  return micros / MICROS_PER_NEURON;
}
