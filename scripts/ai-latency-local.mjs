#!/usr/bin/env node
// Where Milo's reply time goes. Synthetic accounts on a LOCAL stack only; prints numbers, never message content.
//   E2E_URL=http://127.0.0.1:56421 E2E_ANON_KEY=<local anon key> node scripts/ai-latency-local.mjs gateway [N]
//   LATENCY_SECRETS_FILE=<env file> node scripts/ai-latency-local.mjs provider [N]
// "gateway": N chat requests through the real ai-gateway; splits client round trip into network/runtime, database,
//   provider (with attempts) and checks, using the gateway's numeric `timing`.
// "provider": N streamed calls straight to Cloudflare (same model, same size of prompt) to separate time to first
//   token (queueing + prompt processing) from generation. Reads the token from the file; never prints it.
import { readFileSync } from "node:fs";

const phase = process.argv[2] ?? "gateway";
const n = Number(process.argv[3] ?? 8);
const pct = (xs, p) => {
  const s = [...xs].sort((a, b) => a - b);
  return s.length ? s[Math.min(s.length - 1, Math.floor((p / 100) * s.length))] : NaN;
};
const summary = (name, xs) => console.log(`${name.padEnd(28)} p50 ${String(pct(xs, 50)).padStart(6)} ms   p95 ${String(pct(xs, 95)).padStart(6)} ms   max ${String(Math.max(...xs)).padStart(6)} ms`);
const messages = [
  "The gym is too much this week",
  "What should I focus on tonight?",
  "I keep forgetting to read",
  "I have an exam tomorrow, help me plan",
  "How am I doing with the gym?",
  "Give me a small step for today",
];

if (phase === "gateway") {
  const url = process.env.E2E_URL;
  const anon = process.env.E2E_ANON_KEY;
  if (!url || !anon || !/^http:\/\/(127\.0\.0\.1|localhost):/.test(url)) {
    console.error("E2E_URL must be a local stack and E2E_ANON_KEY its anon key.");
    process.exit(2);
  }
  const call = async (path, { method = "GET", token, body, headers = {} } = {}) => {
    const r = await fetch(`${url}${path}`, {
      method,
      headers: { apikey: anon, "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await r.text();
    let json;
    try { json = JSON.parse(text); } catch { json = text; }
    return { status: r.status, json };
  };
  const signup = await call("/auth/v1/signup", { method: "POST", body: { email: `latency.${Date.now()}@example.com`, password: `synthetic-${crypto.randomUUID()}` } });
  const token = signup.json.access_token;
  const id = signup.json.user?.id;
  if (!token) throw new Error(`signup failed: ${signup.status}`);
  await call("/rest/v1/ai_settings", { method: "POST", token, headers: { prefer: "resolution=merge-duplicates,return=minimal" }, body: { user_id: id, external_processing: true, memory_enabled: false } });
  const gym = { title: "Gym", category: "fitness", cadence: "weekly", metric: "count", target: 5, unit: "workouts", progress: 2, done: false, dueToday: true, streak: 0, recent: { met: 1, of: 4 } };
  const rows = [];
  for (let i = 0; i < n; i++) {
    const started = performance.now();
    const r = await call("/functions/v1/ai-gateway", { method: "POST", token, body: {
      task: "milo.chat", requestId: crypto.randomUUID(), message: messages[i % messages.length],
      context: { firstName: "Alex", localDate: "2026-12-04", localHour: 18, goals: [gym], can: ["adjust_goal", "start_focus", "weekly_summary", "add_reminder"], features: ["goals", "reminders", "focus_sessions", "progress_history"] },
    } });
    const client = Math.round(performance.now() - started);
    const t = r.json?.timing;
    rows.push({ status: r.status, client, ...(t ?? {}), runtime: t ? client - t.totalMs : null, error: r.json?.error });
    console.log(t
      ? `#${i + 1} ${r.status} client ${client} ms = runtime+network ${client - t.totalMs} + prep ${t.prepMs} + provider ${t.providerMs} (${t.attempts} attempt${t.attempts === 1 ? "" : "s"}, ${t.outputTokens} out + ${t.reasoningTokens} reasoning tokens) + checks ${t.checkMs} + settle ${t.settleMs}`
      : `#${i + 1} ${r.status} client ${client} ms  ${r.json?.error ?? ""}`);
  }
  const ok = rows.filter((r) => r.totalMs !== undefined);
  console.log(`\n${ok.length}/${rows.length} answered by the model`);
  if (ok.length) {
    summary("client round trip", ok.map((r) => r.client));
    summary("runtime + network", ok.map((r) => r.runtime));
    summary("database (prep + settle)", ok.map((r) => r.prepMs + r.settleMs));
    summary("provider", ok.map((r) => r.providerMs));
    summary("checks + grounding", ok.map((r) => r.checkMs));
    console.log(`retries: ${ok.filter((r) => r.attempts > 1).length}; reasoning tokens p50 ${pct(ok.map((r) => r.reasoningTokens), 50)}, output tokens p50 ${pct(ok.map((r) => r.outputTokens), 50)}`);
  }
} else if (phase === "provider") {
  const file = process.env.LATENCY_SECRETS_FILE;
  if (!file) { console.error("LATENCY_SECRETS_FILE is required"); process.exit(2); }
  const env = Object.fromEntries(readFileSync(file, "utf8").split("\n").filter((l) => l.includes("=")).map((l) => [l.split("=")[0].trim(), l.split("=").slice(1).join("=").trim()]));
  const account = env.CLOUDFLARE_ACCOUNT_ID;
  const key = env.CLOUDFLARE_API_TOKEN;
  if (!account || !key) { console.error("the file has no CLOUDFLARE_ACCOUNT_ID / CLOUDFLARE_API_TOKEN"); process.exit(2); }
  const system = "You are Milo, a warm, brief accountability companion. Reply in JSON {\"reply\": string} with two short sentences. ".repeat(12);
  const ttft = [], total = [];
  for (let i = 0; i < n; i++) {
    const started = performance.now();
    const r = await fetch(`https://api.cloudflare.com/client/v4/accounts/${account}/ai/v1/chat/completions`, {
      method: "POST",
      headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
      body: JSON.stringify({ model: "@cf/openai/gpt-oss-20b", stream: true, max_tokens: 600, reasoning_effort: "low",
        messages: [{ role: "system", content: system }, { role: "user", content: messages[i % messages.length] }] }),
    });
    let first = null;
    const reader = r.body.getReader();
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (first === null && value?.length) first = Math.round(performance.now() - started);
    }
    const end = Math.round(performance.now() - started);
    console.log(`#${i + 1} HTTP ${r.status}  first byte ${first} ms  complete ${end} ms`);
    if (r.ok && first !== null) { ttft.push(first); total.push(end); }
  }
  if (ttft.length) {
    summary("time to first token", ttft);
    summary("generation after first", total.map((t, i) => t - ttft[i]));
    summary("complete", total);
  }
} else {
  console.error("phase: gateway | provider");
  process.exit(2);
}
