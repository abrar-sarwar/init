// send-push: drains the notification outbox (public.notifications, migration 0032) to APNs.
//
// Invoked on a schedule (see docs/NOTIFICATIONS_BACKEND.md; nothing is scheduled by this repository). Each run claims
// due rows with claim_pending_notifications, sends each to every device of its recipient over HTTP/2 with a
// token-based (ES256) provider JWT, then records the outcome with finish_notification_push. Tokens APNs reports as
// gone are removed with remove_push_device.
//
// Environment (set as Edge Function secrets; none are committed):
//   SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY   provided by the Supabase platform to every Edge Function
//   SEND_PUSH_SECRET                          shared secret the scheduler sends as "Authorization: Bearer <secret>"
//   APNS_KEY_ID, APNS_TEAM_ID                 from the Apple Developer account
//   APNS_PRIVATE_KEY                          contents of the AuthKey_<KEY_ID>.p8 file (PKCS#8 PEM)
//   APNS_BUNDLE_ID                            com.initapp.ios (production) ...
//   APNS_BUNDLE_ID_SANDBOX                    ... optional topic for sandbox devices, e.g. com.initapp.ios.dev
//
// No third-party dependencies: fetch (HTTP/2 via ALPN) and WebCrypto only.

type Device = { token: string; environment: "sandbox" | "production" };

type Claimed = {
  id: string;
  user_id: string;
  kind: string;
  category: string;
  title: string;
  body: string;
  link: string;
  actor_id: string | null;
  actor_name: string | null;
  circle_id: string | null;
  circle_name: string | null;
  dedupe_key: string;
  created_at: string;
  sensitive_previews: boolean;
  devices: Device[];
  progress: { done: number; total: number; label?: string } | null;
  actor_avatar: string | null;
  circle_art: Record<string, string> | null;
  circle_avatar_path: string | null;
};

type Outcome = "sent" | "failed" | "skipped";

const BATCH = 100;
const TIME_BUDGET_MS = 45_000;
const JWT_LIFETIME_MS = 50 * 60 * 1000; // Apple accepts a provider token for up to an hour.

// Kinds whose text could reveal something private when previews of sensitive content are off.
const SENSITIVE_KINDS = new Set(["direct_message", "goal_reminder"]);
const GENERIC_COPY: Record<string, { title: string; body: string }> = {
  direct_message: { title: "New message", body: "Open InIt to read it." },
  goal_reminder: { title: "A reminder from InIt", body: "Open InIt to see it." },
};

function env(name: string, required = true): string {
  const value = Deno.env.get(name) ?? "";
  if (required && !value) throw new Error(`missing environment variable ${name}`);
  return value;
}

// ---------------------------------------------------------------------------------------------------------------
// Provider token (ES256), cached for 50 minutes.

let cachedJwt: { token: string; madeAt: number } | null = null;
let cachedKey: CryptoKey | null = null;

function base64url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function signingKey(): Promise<CryptoKey> {
  if (cachedKey) return cachedKey;
  const pem = env("APNS_PRIVATE_KEY").replace(/\\n/g, "\n");
  const base64 = pem.replace(/-----(BEGIN|END) PRIVATE KEY-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
  cachedKey = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  return cachedKey;
}

export async function providerToken(): Promise<string> {
  const now = Date.now();
  if (cachedJwt && now - cachedJwt.madeAt < JWT_LIFETIME_MS) return cachedJwt.token;
  const encoder = new TextEncoder();
  const header = base64url(encoder.encode(JSON.stringify({ alg: "ES256", kid: env("APNS_KEY_ID") })));
  const claims = base64url(encoder.encode(JSON.stringify({ iss: env("APNS_TEAM_ID"), iat: Math.floor(now / 1000) })));
  const input = `${header}.${claims}`;
  // WebCrypto returns the raw r||s signature, which is the JWS ES256 format.
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, await signingKey(), encoder.encode(input));
  cachedJwt = { token: `${input}.${base64url(new Uint8Array(signature))}`, madeAt: now };
  return cachedJwt.token;
}

// ---------------------------------------------------------------------------------------------------------------
// Database calls (PostgREST RPC with the platform-provided server key).

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const key = env("SUPABASE_SERVICE_ROLE_KEY");
  const response = await fetch(`${env("SUPABASE_URL")}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: key, authorization: `Bearer ${key}`, "content-type": "application/json" },
    body: JSON.stringify(args),
  });
  if (!response.ok) throw new Error(`${name} failed with ${response.status}`);
  return await response.json() as T;
}

// ---------------------------------------------------------------------------------------------------------------
// Payload (a contract with the iOS client: docs/NOTIFICATIONS_BACKEND.md).

// The same mapping as PushPayload.Category(kind:) in the app: it decides the buttons and the expanded view.
export function apsCategory(kind: string): string {
  switch (kind) {
    case "friend_request":
      return "FRIEND_REQUEST";
    case "circle_invitation":
      return "CIRCLE_INVITE";
    case "direct_message":
    case "circle_message":
      return "MESSAGE";
    case "friend_accepted":
    case "circle_join_request":
    case "shared_goal":
    case "accountability":
    case "challenge_update":
    case "milestone":
      return "PROGRESS";
    case "achievement":
      return "ACHIEVEMENT";
    case "goal_reminder":
    case "milo":
    case "focus_complete":
      return "REMINDER";
    default:
      return "GENERAL";
  }
}

const CIRCLE_ART_KEYS = new Set(["kind", "emblem", "bg", "fg", "pattern", "initials"]);

// `circleImage` is a signed link to the circle's uploaded photo (made by `signCircleImage`), or null.
export function payloadFor(n: Claimed, circleImage: string | null = null): Record<string, unknown> {
  const generic = !n.sensitive_previews && SENSITIVE_KINDS.has(n.kind) ? GENERIC_COPY[n.kind] : null;
  const init: Record<string, unknown> = {
    v: 1,
    id: n.id,
    kind: n.kind,
    category: n.category,
    link: n.link,
    dedupe: n.dedupe_key,
    // Who it was for: the app refuses an action if a different account is signed in by the time it's pressed.
    to: n.user_id,
  };
  if (n.progress && Number.isInteger(n.progress.done) && Number.isInteger(n.progress.total)) {
    init.progress = { done: n.progress.done, total: n.progress.total, label: n.progress.label ?? "" };
  }
  // Ids are never shown; the app needs them to answer (reply, accept) even when previews are private.
  if (n.actor_id) init.actor_id = n.actor_id;
  if (n.circle_id) init.circle_id = n.circle_id;
  if (generic) {
    // Previews are private: no names or pictures anywhere in the payload, only InIt's own art.
    init.private = true;
  } else {
    if (n.actor_name) init.actor_name = n.actor_name;
    if (n.actor_avatar?.startsWith("https://")) init.actor_avatar = n.actor_avatar;
    if (n.circle_name) init.circle_name = n.circle_name;
    if (n.circle_art) {
      init.circle_art = Object.fromEntries(
        Object.entries(n.circle_art).filter(([key, value]) => CIRCLE_ART_KEYS.has(key) && typeof value === "string"),
      );
    }
    if (circleImage) init.circle_image = circleImage;
  }
  return {
    aps: {
      alert: { title: generic?.title ?? n.title, body: generic?.body ?? n.body },
      sound: "default",
      "thread-id": `${n.category}|${n.circle_id ?? n.actor_id ?? n.kind}`,
      category: apsCategory(n.kind),
      "mutable-content": 1,
    },
    init,
  };
}

export function collapseId(key: string): string {
  const bytes = new TextEncoder().encode(key);
  if (bytes.length <= 64) return key;
  // Cut at 64 bytes without splitting a character.
  return new TextDecoder().decode(bytes.slice(0, 64)).replace(/�+$/, "");
}

// ---------------------------------------------------------------------------------------------------------------
// APNs

type DeviceResult = "sent" | "gone" | "failed";

async function sendToDevice(n: Claimed, device: Device, payload: string): Promise<DeviceResult> {
  const host = device.environment === "sandbox" ? "https://api.sandbox.push.apple.com" : "https://api.push.apple.com";
  const topic = device.environment === "sandbox"
    ? (env("APNS_BUNDLE_ID_SANDBOX", false) || env("APNS_BUNDLE_ID"))
    : env("APNS_BUNDLE_ID");
  const response = await fetch(`${host}/3/device/${device.token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${await providerToken()}`,
      "apns-push-type": "alert",
      "apns-topic": topic,
      "apns-collapse-id": collapseId(n.dedupe_key),
      "apns-priority": n.category === "summaries" ? "5" : "10",
      "content-type": "application/json",
    },
    body: payload,
  });
  if (response.status === 200) {
    await response.body?.cancel();
    return "sent";
  }
  let reason = "";
  try {
    reason = (await response.json())?.reason ?? "";
  } catch {
    // no body
  }
  if (response.status === 410 || reason === "BadDeviceToken" || reason === "Unregistered") return "gone";
  if (reason === "ExpiredProviderToken" || reason === "InvalidProviderToken") cachedJwt = null;
  console.warn(`apns ${response.status} ${reason} for notification ${n.id}`);
  return "failed";
}

// A one-hour signed link to a circle's photo in the private `circle-avatars` bucket, or null (no photo, or signing
// failed: the app then draws the circle's emblem instead).
async function signCircleImage(path: string | null): Promise<string | null> {
  if (!path || !/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(jpg|png)$/.test(path)) return null;
  try {
    const key = env("SUPABASE_SERVICE_ROLE_KEY");
    const base = env("SUPABASE_URL");
    const response = await fetch(`${base}/storage/v1/object/sign/circle-avatars/${path}`, {
      method: "POST",
      headers: { apikey: key, authorization: `Bearer ${key}`, "content-type": "application/json" },
      body: JSON.stringify({ expiresIn: 3600 }),
    });
    if (!response.ok) return null;
    const signed = (await response.json())?.signedURL as string | undefined;
    if (!signed) return null;
    const url = new URL(`${base}/storage/v1${signed.startsWith("/") ? "" : "/"}${signed}`);
    return url.protocol === "https:" ? url.toString() : null;
  } catch {
    return null;
  }
}

async function deliver(n: Claimed): Promise<Outcome> {
  if (!n.devices?.length) return "skipped";
  const generic = !n.sensitive_previews && SENSITIVE_KINDS.has(n.kind);
  const circleImage = generic ? null : await signCircleImage(n.circle_avatar_path);
  const payload = JSON.stringify(payloadFor(n, circleImage));
  const results = await Promise.all(n.devices.map(async (device) => {
    try {
      const result = await sendToDevice(n, device, payload);
      if (result === "gone") await rpc("remove_push_device", { p_token: device.token });
      return result;
    } catch (error) {
      console.warn(`send failed for notification ${n.id}: ${error instanceof Error ? error.message : error}`);
      return "failed" as const;
    }
  }));
  if (results.includes("sent")) return "sent";
  if (results.every((r) => r === "gone")) return "skipped";
  return "failed";
}

// ---------------------------------------------------------------------------------------------------------------

function authorised(request: Request): boolean {
  const secret = env("SEND_PUSH_SECRET");
  const given = request.headers.get("authorization") ?? "";
  const expected = `Bearer ${secret}`;
  if (given.length !== expected.length) return false;
  let diff = 0;
  for (let i = 0; i < given.length; i++) diff |= given.charCodeAt(i) ^ expected.charCodeAt(i);
  return diff === 0;
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return new Response("method not allowed", { status: 405 });
  if (!authorised(request)) return new Response("unauthorized", { status: 401 });

  const started = Date.now();
  const counts: Record<Outcome, number> = { sent: 0, failed: 0, skipped: 0 };
  try {
    while (Date.now() - started < TIME_BUDGET_MS) {
      const batch = await rpc<Claimed[]>("claim_pending_notifications", { p_limit: BATCH });
      if (batch.length === 0) break;
      for (const n of batch) {
        const outcome = await deliver(n);
        counts[outcome] += 1;
        await rpc("finish_notification_push", { p_id: n.id, p_state: outcome });
      }
      if (batch.length < BATCH) break;
    }
  } catch (error) {
    console.error(`send-push stopped: ${error instanceof Error ? error.message : error}`);
    return Response.json({ ok: false, ...counts }, { status: 500 });
  }
  return Response.json({ ok: true, ...counts });
});
