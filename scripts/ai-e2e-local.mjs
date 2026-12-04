#!/usr/bin/env node
// End-to-end check of the InIt AI gateway on the real Supabase Edge runtime against a LOCAL stack, with synthetic
// accounts only. Never point this at a hosted project. Usage (see docs/ai/e2e-verification.md):
//   E2E_URL=http://127.0.0.1:56321 E2E_ANON_KEY=<local anon key> node scripts/ai-e2e-local.mjs live|mock|off
// Optional: E2E_SECRETS_FILE=<env file> to check that no secret value ever appears in a response.
// Uses the anon key and each synthetic person's own session only: no service-role key.
import { readFileSync } from "node:fs";

const url = process.env.E2E_URL;
const anon = process.env.E2E_ANON_KEY;
const phase = process.argv[2] ?? "live";
if (!url || !anon || !/^http:\/\/(127\.0\.0\.1|localhost):/.test(url)) {
  console.error("E2E_URL must be a local stack (http://127.0.0.1:…) and E2E_ANON_KEY its anon key.");
  process.exit(2);
}
// Only the values that are secret (a model name such as @cf/openai/gpt-oss-20b is returned on purpose).
const SECRET_KEYS = /^(CLOUDFLARE_API_TOKEN|CLOUDFLARE_ACCOUNT_ID|AI_GATEWAY_KEY|GEMINI_API_KEY|OPENAI_COMPATIBLE_API_KEY|SUPABASE_SERVICE_ROLE_KEY)$/;
const secrets = process.env.E2E_SECRETS_FILE
  ? readFileSync(process.env.E2E_SECRETS_FILE, "utf8").split("\n")
    .map((l) => [l.split("=")[0].trim(), l.split("=").slice(1).join("=").trim()])
    .filter(([k, v]) => SECRET_KEYS.test(k) && v.length >= 8)
  : [];
const results = [];
const seen = [];
function check(name, ok, detail = "") {
  results.push({ name, ok, detail });
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? `  (${detail})` : ""}`);
}

async function call(path, { method = "GET", token, body, headers = {} } = {}) {
  const response = await fetch(`${url}${path}`, {
    method,
    headers: { apikey: anon, "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  seen.push(text + JSON.stringify([...response.headers]));
  let json;
  try {
    json = JSON.parse(text);
  } catch {
    json = text;
  }
  return { status: response.status, json };
}

async function signUp(name) {
  const email = `${name}.${Date.now()}@example.com`;
  const r = await call("/auth/v1/signup", { method: "POST", body: { email, password: `synthetic-${crypto.randomUUID()}` } });
  if (!r.json.access_token) throw new Error(`signup failed: ${r.status} ${JSON.stringify(r.json)}`);
  return { token: r.json.access_token, id: r.json.user.id };
}

const gateway = (token, body) => call("/functions/v1/ai-gateway", { method: "POST", token, body });
const gym = { title: "Gym", category: "fitness", cadence: "weekly", metric: "count", target: 5, unit: "workouts", progress: 2, done: false, dueToday: true, streak: 0, recent: { met: 1, of: 4 } };
const chat = (message, extra = {}) => ({
  task: "milo.chat", requestId: crypto.randomUUID(), message,
  context: { firstName: "Alex", localDate: "2026-12-04", localHour: 18, goals: [gym], adjustments: [{ ref: "g1", kind: "lower_target", from: 5, to: 3 }],
    can: ["adjust_goal", "start_focus", "weekly_summary", "add_reminder"], features: ["goals", "reminders", "focus_sessions", "progress_history"] },
  ...extra,
});
const consent = (person, on) => call("/rest/v1/ai_settings", {
  method: "POST", token: person.token, headers: { prefer: "resolution=merge-duplicates,return=minimal" },
  body: { user_id: person.id, external_processing: on, memory_enabled: on },
});
const events = async (person) => (await call("/rest/v1/ai_usage_events?select=user_id,task,outcome,model,cost_micros", { token: person.token })).json;

if (phase === "off") {
  const carol = await signUp("off");
  const r = await gateway(carol.token, chat("hi"));
  check("kill switch: AI_ENABLED=false answers 503 disabled before anything else", r.status === 503 && r.json.error === "disabled", `${r.status}`);
} else if (phase === "mock") {
  const dana = await signUp("burst");
  await consent(dana, true);
  const all = await Promise.all(Array.from({ length: 10 }, () => gateway(dana.token, chat("hi"))));
  const served = all.filter((r) => r.status === 200).length;
  check("concurrency: 10 simultaneous requests with a limit of 3 serve exactly 3", served === 3, `${served} served, statuses ${[...new Set(all.map((r) => r.status))]}`);
  const daily = (await call("/rest/v1/ai_usage_daily?select=requests", { token: dana.token })).json;
  check("concurrency: the database counter says 3", daily[0]?.requests === 3, JSON.stringify(daily));
} else {
  const alice = await signUp("alice");
  const bob = await signUp("bob");

  // Authentication.
  let r = await gateway(undefined, chat("hi"));
  check("no session is refused", r.status === 401, `${r.status}`);
  r = await gateway("not-a-jwt", chat("hi"));
  check("a forged session is refused", r.status === 401, `${r.status}`);

  // Consent is enforced by the backend.
  r = await gateway(alice.token, chat("hi"));
  check("without consent the gateway refuses (403 consent_required)", r.status === 403 && r.json.error === "consent_required", `${r.status} ${r.json.error}`);
  check("without consent no usage event exists (no model call)", (await events(alice)).length === 0);
  await consent(alice, true);

  // A real answer from Cloudflare through the Edge runtime.
  const started = Date.now();
  r = await gateway(alice.token, chat("Five days a week at the gym is too much for me"));
  const ms = Date.now() - started;
  check("live: consented request is answered by the model", r.status === 200 && r.json.source === "model", `${r.status} ${ms} ms ${r.json.model ?? ""}`);
  console.log(`      reply: ${JSON.stringify(r.json.reply)}  action: ${JSON.stringify(r.json.action ?? null)}  usage: ${JSON.stringify(r.json.usage)}`);
  check("live: no number in the reply that InIt did not send", !/\b(?!2\b|3\b|5\b|40\b|1\b|4\b)\d+/.test(r.json.reply ?? "") && !/\b4 workouts|\b6\b/.test(r.json.reply ?? ""));
  check("live: an action is only data in the response; nothing was changed in the database", (await call("/rest/v1/goals?select=id", { token: alice.token })).json.length === 0);

  // Identity comes from the session, never the body.
  r = await gateway(alice.token, { ...chat("hi again"), userId: bob.id });
  const aliceEvents = await events(alice);
  check("a user id in the body is ignored: usage is recorded for the session's user", aliceEvents.length === 2 && aliceEvents.every((e) => e.user_id === alice.id), `${aliceEvents.length} events`);
  check("usage events hold no message or reply text", aliceEvents.every((e) => !("reply" in e) && !("message" in e)) && !JSON.stringify(aliceEvents).includes("gym is too much"));
  check("per-user isolation: Bob sees none of Alice's usage", (await events(bob)).length === 0);

  // Usage cannot be manipulated by the client.
  r = await call("/rest/v1/ai_usage_events", { method: "POST", token: alice.token, body: { user_id: alice.id, task: "milo.chat", outcome: "ok", cost_micros: 0 } });
  check("client cannot insert usage events", r.status >= 400, `${r.status}`);
  r = await call("/rest/v1/ai_usage_daily?user_id=eq." + alice.id, { method: "PATCH", token: alice.token, headers: { prefer: "return=representation" }, body: { requests: 0, cost_micros: 0 } });
  check("client cannot reset its daily counters", r.status >= 400 || (Array.isArray(r.json) && r.json.length === 0), `${r.status}`);
  r = await call("/rest/v1/rpc/ai_reserve", { method: "POST", token: alice.token, body: { p_estimate_micros: 0, p_user_daily_requests: 1e6, p_user_daily_cost_micros: 1e9, p_global_daily_cost_micros: 1e9 } });
  check("client cannot call the gateway-only reserve function", r.status >= 400, `${r.status}`);
  r = await call("/rest/v1/rpc/ai_reserve", { method: "POST", token: alice.token, headers: { "x-init-ai-gateway": "guessed-value" }, body: { p_estimate_micros: 0, p_user_daily_requests: 1e6, p_user_daily_cost_micros: 1e9, p_global_daily_cost_micros: 1e9 } });
  check("a guessed gateway header is refused", r.status >= 400, `${r.status}`);

  // Memories are per person.
  await consent(bob, true);
  r = await call("/rest/v1/ai_memories", { method: "POST", token: bob.token, headers: { prefer: "return=minimal" }, body: { kind: "preference", content: "Likes early runs", source: "user_stated", consent_status: "approved" } });
  const bobMemories = (await call("/rest/v1/ai_memories?select=content", { token: bob.token })).json;
  const aliceMemories = (await call("/rest/v1/ai_memories?select=content", { token: alice.token })).json;
  check("per-user isolation: Bob's approved memory exists and only Bob can read it", r.status < 300 && bobMemories.length === 1 && Array.isArray(aliceMemories) && aliceMemories.length === 0, `bob insert ${r.status}, bob sees ${bobMemories.length}, alice sees ${aliceMemories.length}`);
  r = await call("/rest/v1/ai_memories", { method: "POST", token: alice.token, headers: { prefer: "return=minimal" }, body: { user_id: bob.id, kind: "preference", content: "planted", source: "user_stated", consent_status: "approved" } });
  check("Alice cannot plant a memory in Bob's account", r.status >= 400 && (await call("/rest/v1/ai_memories?select=content", { token: bob.token })).json.length === 1, `${r.status}`);

  // Account deletion.
  r = await call("/rest/v1/rpc/delete_my_account", { method: "POST", token: alice.token, body: {} });
  check("account deletion runs for the signed-in person", r.status < 300, `${r.status} ${JSON.stringify(r.json).slice(0, 120)}`);
  console.log(`ALICE_ID=${alice.id}`);
}

if (secrets.length) {
  const leaked = secrets.filter(([, v]) => seen.some((text) => text.includes(v))).map(([k]) => k);
  check("no secret value (provider token, account id, gateway key) appears in any response", leaked.length === 0, leaked.length ? `found: ${leaked.join(", ")}` : `${secrets.length} values checked`);
}
const failed = results.filter((r) => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} passed (${phase})`);
process.exit(failed.length ? 1 : 0);
