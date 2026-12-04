// InIt AI gateway: the only way the app reaches an AI provider. Supabase Edge Function (Deno).
//
// Secrets (set with `supabase secrets set`, never committed; see docs/ai/gemini-setup.md):
//   AI_ENABLED, AI_PROVIDER, AI_MODEL, AI_FALLBACK_MODEL, AI_MAX_OUTPUT_TOKENS, GEMINI_API_KEY,
//   AI_GATEWAY_KEY (the shared header value whose SHA-256 is in init_ai.gateway_key), limits (config.ts).
// SUPABASE_URL and SUPABASE_ANON_KEY are provided by the platform. No elevated database key is used.
import { loadConfig } from "../_shared/ai/config.ts";
import { handleGatewayRequest } from "../_shared/ai/orchestrator.ts";
import { PostgrestStore, verifyUser } from "../_shared/ai/postgrest-store.ts";
import { makeProvider } from "../_shared/ai/providers/index.ts";
import type { FetchLike } from "../_shared/ai/types.ts";
import { LIMITS } from "../_shared/ai/validate.ts";

declare const Deno: {
  env: { get(name: string): string | undefined };
  serve(handler: (request: Request) => Response | Promise<Response>): void;
};

const env = (name: string) => Deno.env.get(name);
const fetcher: FetchLike = (url, init) => fetch(url, init);

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
}

/** Operational log line: structured, no text, no user ids (enforced by the orchestrator's callers). */
function log(event: Record<string, string | number | boolean>) {
  console.log(JSON.stringify({ fn: "ai-gateway", ...event }));
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return json(405, { ok: false, error: "invalid_request", retryable: false });

  const config = loadConfig(env);
  // The kill switch is checked before anything else, including authentication and the body.
  if (!config.enabled) return json(503, { ok: false, error: "disabled", retryable: false });

  const supabaseUrl = env("SUPABASE_URL");
  const anonKey = env("SUPABASE_ANON_KEY");
  const gatewayKey = env("AI_GATEWAY_KEY");
  if (!supabaseUrl || !anonKey || !gatewayKey) {
    log({ event: "misconfigured" });
    return json(503, { ok: false, error: "disabled", retryable: false });
  }

  const jwt = (request.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  const userId = await verifyUser(supabaseUrl, anonKey, jwt, fetcher);
  if (!userId) return json(401, { ok: false, error: "unauthenticated", retryable: false });

  const length = Number(request.headers.get("content-length") ?? "0");
  if (length > LIMITS.bodyBytes) return json(413, { ok: false, error: "invalid_request", retryable: false });
  const raw = await request.text();
  if (raw.length > LIMITS.bodyBytes) return json(413, { ok: false, error: "invalid_request", retryable: false });
  let body: unknown;
  try {
    body = JSON.parse(raw);
  } catch {
    return json(400, { ok: false, error: "invalid_request", retryable: false });
  }

  try {
    const provider = makeProvider(config, env, fetcher);
    const store = new PostgrestStore({ supabaseUrl, anonKey, userJwt: jwt, gatewayKey, fetcher });
    const result = await handleGatewayRequest(userId, body, {
      config,
      provider,
      store,
      now: Date.now,
      sleep: (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
      log,
    });
    return json(result.status, result.body);
  } catch (error) {
    // Database or configuration failure: fail closed, never call the provider unaccounted.
    log({ event: "internal_error", kind: error instanceof Error ? error.name : "unknown" });
    return json(503, { ok: false, error: "provider_unavailable", retryable: true });
  }
});
