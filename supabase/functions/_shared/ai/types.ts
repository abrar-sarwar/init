// InIt AI: provider-independent types.
//
// Everything in `_shared/ai` is plain TypeScript with no Deno, Node or Supabase imports, so the same
// modules run in the Edge Function (Deno) and in the unit tests (`node --test`). Only
// `ai-gateway/index.ts` touches the runtime, the network client and the database.

/** A JSON Schema subset the gateway validates model output against (see validate.ts). */
export type JSONSchema = {
  type: "object" | "array" | "string" | "number" | "integer" | "boolean";
  properties?: Record<string, JSONSchema>;
  required?: string[];
  items?: JSONSchema;
  enum?: readonly (string | number)[];
  maxLength?: number;
  minLength?: number;
  minimum?: number;
  maximum?: number;
  maxItems?: number;
  description?: string;
};

export type ChatTurn = { role: "user" | "model"; text: string };

/** What a provider is asked to do. Provider-neutral: no Gemini (or other vendor) field names. */
export type ProviderRequest = {
  model: string;
  system: string;
  /** Conversation turns, oldest first. The last one is the current request. */
  turns: ChatTurn[];
  maxOutputTokens: number;
  /** When set, the provider must return JSON matching this schema. */
  responseSchema?: JSONSchema;
  /** Lowest reasoning effort the task needs. Providers map it to their own control, or ignore it. */
  reasoning: "minimal" | "low";
  /** Extra output tokens a reasoning model may spend thinking before the answer (gpt-oss counts them as output). */
  reasoningHeadroomTokens?: number;
  timeoutMs: number;
};

export type TokenUsage = {
  inputTokens: number;
  outputTokens: number;
  /** Reasoning tokens, billed as output by most providers. Already counted in neither of the above. */
  reasoningTokens: number;
};

export type ProviderResult = {
  text: string;
  usage: TokenUsage;
  model: string;
  finishReason: "stop" | "length" | "safety" | "other";
};

export type ProviderErrorKind =
  | "timeout"
  | "rate_limited" // the provider throttled us (429)
  | "quota_exhausted" // billing/quota is out; retrying will not help
  | "unavailable" // 5xx or network failure; a bounded retry may help
  | "invalid_request" // our bug; never retried
  | "blocked" // the provider's own safety filter refused
  | "malformed"; // the provider answered with something unreadable

export class ProviderError extends Error {
  readonly kind: ProviderErrorKind;
  readonly status?: number;
  constructor(kind: ProviderErrorKind, message: string, status?: number) {
    super(message);
    this.kind = kind;
    this.status = status;
    this.name = "ProviderError";
  }

  get retryable(): boolean {
    return this.kind === "timeout" || this.kind === "unavailable" || this.kind === "rate_limited";
  }
}

export type ProviderCapabilities = {
  structuredOutput: boolean;
  streaming: boolean;
  toolCalling: boolean;
  embeddings: boolean;
};

/**
 * The one interface every inference provider implements. Adding OpenAI, Anthropic or a self-hosted
 * model means one new file implementing this and one line in providers/index.ts; nothing in the
 * orchestrator, the tasks or the iOS app changes.
 */
export interface AIProvider {
  readonly name: string;
  readonly capabilities: ProviderCapabilities;
  generate(request: ProviderRequest, signal?: AbortSignal): Promise<ProviderResult>;
}

export type FetchLike = (input: string, init: {
  method: string;
  headers: Record<string, string>;
  body?: string;
  signal?: AbortSignal;
}) => Promise<{ ok: boolean; status: number; text(): Promise<string> }>;
