#!/usr/bin/env node
// InIt AI monthly inference cost estimate. All inputs are assumptions; change them on the command line:
//   node scripts/ai-cost-estimate.mjs --in=0.30 --out=2.50 --adoption=0.6 --chats=3
// Prices are USD per 1M tokens (gemini-3.5-flash-lite paid tier, checked 2026-12-03; output includes thinking).
const arg = (name, fallback) => {
  const hit = process.argv.find((a) => a.startsWith(`--${name}=`));
  return hit ? Number(hit.split("=")[1]) : fallback;
};
const price = { in: arg("in", 0.30), out: arg("out", 2.50) };
const adoption = arg("adoption", 1.0); // share of daily active users who turned InIt AI on
const days = arg("days", 30);
// Per-request tokens, measured from the prompts in supabase/functions/_shared/ai (system + context + history).
const tasks = {
  "milo.chat": { perDay: arg("chats", 3), input: 1200, output: 120 },
  "milo.daily_checkin": { perDay: arg("checkins", 2), input: 900, output: 60 },
  "goals.generate": { perDay: arg("goals", 0.1), input: 900, output: 400 },
};
const heavy = { share: arg("heavyShare", 0.2), chatsPerDay: arg("heavyChats", 40), dailyCapUsd: arg("cap", 0.02) };
const cost = (t) => (t.input * price.in + t.output * price.out) / 1e6;
const perUserDay = Object.values(tasks).reduce((sum, t) => sum + t.perDay * cost(t), 0);
const heavyDay = Math.min(heavy.dailyCapUsd, heavy.chatsPerDay * cost(tasks["milo.chat"]) + tasks["milo.daily_checkin"].perDay * cost(tasks["milo.daily_checkin"]));
console.log("Per request (USD):", Object.fromEntries(Object.entries(tasks).map(([k, t]) => [k, cost(t).toFixed(5)])));
console.log(`Typical user: $${perUserDay.toFixed(4)}/day, $${(perUserDay * days).toFixed(3)}/month`);
console.log(`Heavy user (capped at $${heavy.dailyCapUsd}/day): $${heavyDay.toFixed(4)}/day, $${(heavyDay * days).toFixed(2)}/month`);
console.log(`\n${"DAU".padStart(8)} ${"typical/month".padStart(15)} ${"stress/month".padStart(15)}`);
for (const dau of [100, 1_000, 10_000, 100_000]) {
  const users = dau * adoption;
  const typical = users * perUserDay * days;
  const stress = (users * (1 - heavy.share) * perUserDay + users * heavy.share * heavyDay) * days;
  console.log(`${String(dau).padStart(8)} ${("$" + typical.toFixed(0)).padStart(15)} ${("$" + stress.toFixed(0)).padStart(15)}`);
}

// ---- Model comparison: node scripts/ai-cost-estimate.mjs --compare ----
// Prices verified 2026-12-04 (Cloudflare) and 2026-12-03 (Gemini). gpt-oss spends output tokens reasoning even at
// "low" effort; the reasoning numbers below are ASSUMPTIONS until a live run of milo-evals.test.ts measures them.
if (process.argv.includes("--compare")) {
  const MICROS_PER_NEURON = 11; // $0.011 per 1,000 neurons
  const FREE_BUDGET_NEURONS = 9_000; // the gateway's free-tier brake (90% of 10,000)
  const models = [
    { id: "gemini-3.5-flash-lite", in: 0.3, out: 2.5, reasoning: { chat: 0, checkin: 0, goal: 150 } },
    { id: "@cf/openai/gpt-oss-20b", in: 0.2, out: 0.3, reasoning: { chat: 150, checkin: 100, goal: 300 } },
    { id: "@cf/openai/gpt-oss-120b", in: 0.35, out: 0.75, reasoning: { chat: 150, checkin: 100, goal: 300 } },
  ];
  // gpt-oss: the schema goes in the instructions (no JSON mode), about 150 extra input tokens per request.
  const shape = { chat: { in: 1200, out: 120, perDay: 3 }, checkin: { in: 900, out: 60, perDay: 2 }, goal: { in: 900, out: 250, perDay: 0.1 } };
  console.log("\n| model | chat µ$ (neurons) | check-in µ$ (neurons) | goal µ$ (neurons) | typical user/day µ$ | users/day inside 9,000 free neurons | 10k DAU / month |");
  console.log("|---|---|---|---|---|---|---|");
  for (const m of models) {
    const extra = m.id.startsWith("@cf") ? 150 : 0;
    const cost = (task) => (shape[task].in + extra) * m.in + (shape[task].out + m.reasoning[task]) * m.out; // micro-dollars
    const c = { chat: cost("chat"), checkin: cost("checkin"), goal: cost("goal") };
    const day = c.chat * shape.chat.perDay + c.checkin * shape.checkin.perDay + c.goal * shape.goal.perDay;
    const n = (x) => (x / MICROS_PER_NEURON).toFixed(1);
    const freeUsers = m.id.startsWith("@cf") ? Math.floor((FREE_BUDGET_NEURONS * MICROS_PER_NEURON) / day) : "n/a";
    console.log(`| ${m.id} | ${c.chat.toFixed(0)} (${n(c.chat)}) | ${c.checkin.toFixed(0)} (${n(c.checkin)}) | ${c.goal.toFixed(0)} (${n(c.goal)}) | ${day.toFixed(0)} | ${freeUsers} | $${((day * 10_000 * 30) / 1e6).toFixed(0)} |`);
  }
}
