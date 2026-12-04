// The production AIStore: PostgREST calls made WITH THE PERSON'S OWN JWT, so row-level security scopes
// every read and write to them. No elevated database key is used anywhere in the gateway.
// Usage reservation and settlement go through `ai_reserve` / `ai_settle`, which also require the
// gateway's shared header (migration 0031), so the app cannot call them directly.
import type { AIConfig } from "./config.ts";
import type { AIStore, Consent, GatewaySuccess, ReserveOutcome, UsageRecord } from "./orchestrator.ts";
import type { FetchLike } from "./types.ts";

export class PostgrestStore implements AIStore {
  private readonly base: string;
  private readonly headers: Record<string, string>;
  private readonly gatewayHeaders: Record<string, string>;
  private readonly fetcher: FetchLike;
  private readonly now: () => number;

  constructor(options: { supabaseUrl: string; anonKey: string; userJwt: string; gatewayKey: string; fetcher: FetchLike; now?: () => number }) {
    this.base = `${options.supabaseUrl.replace(/\/$/, "")}/rest/v1`;
    this.headers = { apikey: options.anonKey, authorization: `Bearer ${options.userJwt}`, "content-type": "application/json" };
    this.gatewayHeaders = { ...this.headers, "x-init-ai-gateway": options.gatewayKey };
    this.fetcher = options.fetcher;
    this.now = options.now ?? Date.now;
  }

  private async request(method: string, path: string, body?: unknown, extra: Record<string, string> = {}, gateway = false): Promise<unknown> {
    const response = await this.fetcher(`${this.base}${path}`, {
      method,
      headers: { ...(gateway ? this.gatewayHeaders : this.headers), ...extra },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    if (!response.ok) throw new Error(`database ${method} ${path.split("?")[0]} failed with ${response.status}`);
    return text ? JSON.parse(text) : null;
  }

  async consent(_userId: string): Promise<Consent> {
    const rows = await this.request("GET", "/ai_settings?select=external_processing,memory_enabled&limit=1") as Array<Record<string, boolean>>;
    const row = rows?.[0];
    return { externalProcessing: row?.external_processing === true, memory: row?.memory_enabled === true };
  }

  async approvedMemories(_userId: string, limit: number): Promise<string[]> {
    const now = new Date(this.now()).toISOString();
    const rows = await this.request(
      "GET",
      `/ai_memories?select=content&consent_status=eq.approved&or=(expires_at.is.null,expires_at.gt.${encodeURIComponent(now)})&order=updated_at.desc&limit=${limit}`,
    ) as Array<{ content: string }>;
    return (rows ?? []).map((r) => r.content);
  }

  async reserve(_userId: string, estimateMicros: number, config: AIConfig): Promise<ReserveOutcome> {
    const outcome = await this.request("POST", "/rpc/ai_reserve", {
      p_estimate_micros: estimateMicros,
      p_user_daily_requests: config.userDailyRequests,
      p_user_daily_cost_micros: config.userDailyCostMicros,
      p_global_daily_cost_micros: config.globalDailyCostMicros,
    }, {}, true);
    return outcome as ReserveOutcome;
  }

  async settle(_userId: string, reservedMicros: number, r: UsageRecord): Promise<void> {
    await this.request("POST", "/rpc/ai_settle", {
      p_reserved_micros: reservedMicros,
      p_task: r.task,
      p_provider: r.provider,
      p_model: r.model.slice(0, 80),
      p_prompt_version: r.promptVersion,
      p_outcome: r.outcome.slice(0, 40),
      p_input_tokens: r.inputTokens,
      p_output_tokens: r.outputTokens,
      p_cost_micros: r.costMicros,
      p_latency_ms: r.latencyMs,
    }, {}, true);
  }

  async cacheGet(_userId: string, key: string): Promise<GatewaySuccess | null> {
    const now = new Date(this.now()).toISOString();
    const rows = await this.request(
      "GET",
      `/ai_response_cache?select=body&cache_key=eq.${encodeURIComponent(key)}&expires_at=gt.${encodeURIComponent(now)}&limit=1`,
    ) as Array<{ body: GatewaySuccess }>;
    return rows?.[0]?.body ?? null;
  }

  async cachePut(_userId: string, key: string, value: GatewaySuccess, ttlSeconds: number): Promise<void> {
    const expires = new Date(this.now() + ttlSeconds * 1000).toISOString();
    await this.request("POST", "/ai_response_cache?on_conflict=user_id,cache_key", { cache_key: key, body: value, expires_at: expires }, {
      prefer: "resolution=merge-duplicates,return=minimal",
    });
  }
}

/** Resolves the caller from their access token with Supabase Auth. The body's user id is never consulted. */
export async function verifyUser(supabaseUrl: string, anonKey: string, jwt: string, fetcher: FetchLike): Promise<string | null> {
  if (!/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(jwt)) return null;
  try {
    const response = await fetcher(`${supabaseUrl.replace(/\/$/, "")}/auth/v1/user`, {
      method: "GET",
      headers: { apikey: anonKey, authorization: `Bearer ${jwt}` },
    });
    if (!response.ok) return null;
    const user = JSON.parse(await response.text()) as { id?: string; role?: string };
    return typeof user.id === "string" && user.role !== "anon" ? user.id : null;
  } catch {
    return null;
  }
}
