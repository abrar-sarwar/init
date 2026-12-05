// Numerical grounding, typed actions and task routing. Regression tests for "InIt is the source of truth for
// every number": the model may only name InIt's figures, never write its own.
import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { amount, buildFacts, buildStatements, ground, singular } from "../grounding.ts";
import { checkAction, checkModelOutput, minimizeContext, type MinimalContext } from "../validate.ts";
import { TASKS } from "../tasks.ts";
import { costMicros, loadConfig, modelFor } from "../config.ts";
import { renderContext } from "../context-render.ts";

const gym = { title: "Gym", category: "fitness", cadence: "weekly", metric: "count", target: 5, unit: "workouts", progress: 2, streak: 3, recent: { met: 1, of: 4 } };
const ctx: MinimalContext = minimizeContext(
  {
    goals: [gym, { title: "Run a 5K", category: "fitness", cadence: "weekly", metric: "count", target: 3, unit: "runs", progress: 0 }],
    adjustments: [{ ref: "g1", kind: "lower_target", from: 5, to: 3 }],
    today: { due: 2, done: 0 },
    can: ["adjust_goal", "start_focus", "weekly_summary", "add_reminder", "not_a_kind"],
    features: ["goals", "reminders", "teleportation"],
    patterns: [{ kind: "overambitious", ref: "g1" }, { kind: "mind_reading" }],
  },
  TASKS["milo.chat"].allowedContext,
);
const chat = TASKS["milo.chat"];
const reply = (text: string, extra: Record<string, unknown> = {}) => JSON.stringify({ reply: text, intent: "plan", ...extra });

describe("facts", () => {
  it("are InIt's own values", () => {
    const f = buildFacts(ctx);
    assert.equal(f["g1.target"], "5 workouts");
    assert.equal(f["g1.done"], "2 workouts");
    assert.equal(f["g1.left"], "3 workouts");
    assert.equal(f["g1.percent"], "40%");
    assert.equal(f["g1.streak"], "3 weeks");
    assert.equal(f["g1.recent"], "1 of the last 4");
    assert.equal(f["g1.suggested"], "3 workouts");
    assert.equal(f["today.done"], "0");
  });
  it("formats amounts without inventing units", () => {
    assert.equal(amount(1, "workouts", "count"), "1 workout");
    assert.equal(amount(1, "glass", "quantity"), "1 glass");
    assert.equal(amount(30, "", "duration"), "30 minutes");
    assert.equal(amount(1, "", "completion"), "done");
    assert.equal(amount(2.5, "km", "quantity"), "2.5 km");
  });
});

describe("grounding: target 5, InIt recommends 3", () => {
  const f = buildStatements(ctx);
  for (const invented of ["4", "6", "four", "six", "4 workouts", "6 workouts"]) {
    it(`never shows an invented "${invented}"`, () => {
      const r = ground(`How about ${invented} a week instead? You can do this.`, f, ["Gym", "Run a 5K"], false);
      assert.ok(r.ok);
      assert.ok(!/\b(4|6|four|six)\b/i.test(r.text), r.text);
      assert.equal(r.text, "You can do this.");
    });
  }
  it("shows exactly InIt's suggestion through the placeholder", () => {
    const r = ground("{g1.target} {g1.suggested} Would that feel more doable?", f, [], false);
    assert.deepEqual(r, {
      ok: true,
      text: "Your Gym target is 5 workouts a week. InIt suggests 3 workouts a week for Gym, if you'd like to change it. Would that feel more doable?",
      dropped: 0,
    });
  });
  it("drops a sentence with an unknown placeholder", () => {
    const r = ground("You are at {g1.calories}. Want a smaller step?", f, [], false);
    assert.ok(r.ok && r.text === "Want a smaller step?");
  });
  it("a reply that is nothing but invented numbers is rejected", () => {
    assert.deepEqual(ground("Try 4 workouts.", f, [], false), { ok: false, reason: "ungrounded" });
  });
  it("lets a goal title with digits through", () => {
    const r = ground("Run a 5K is still open this week.", f, ["Run a 5K"], false);
    assert.ok(r.ok && r.text.includes("Run a 5K"));
  });
  for (const word of ["twice", "a dozen", "half", "the third"]) {
    it(`treats "${word}" as a number`, () => {
      assert.equal(ground(`Go ${word} this week.`, f, [], false).ok, false);
    });
  }
  it("allows 'one' in an idiom but not as an amount", () => {
    assert.ok(ground("Take it one step at a time.", f, [], false).ok);
    assert.equal(ground("Try one more workout.", f, [], false).ok, false);
  });
});

describe("grounding: suggested actions never claimed as done", () => {
  const f = buildStatements(ctx);
  for (const claim of [
    "I've lowered your target to {g1.suggested}.",
    "I have set a reminder for the evening.",
    "Your target is now {g1.suggested}.",
    "Your goal has been updated.",
    "InIt has lowered it for you.",
    "All set!",
    "I went ahead and scheduled a focus session.",
    "Your reminder was added.",
  ]) {
    it(`drops "${claim}"`, () => {
      const r = ground(`${claim} Want to try it?`, f, [], false);
      assert.ok(r.ok);
      assert.equal(r.text, "Want to try it?");
    });
  }
  it("drops a completion claim when InIt says nothing was completed", () => {
    const r = ground("You've completed your workouts. Nice rhythm.", f, [], false);
    assert.ok(r.ok && r.text === "Nice rhythm.");
  });
  it("keeps a completion claim when InIt says something was completed", () => {
    assert.ok(ground("You've completed today's check-in.", f, [], true).ok);
  });
});

describe("model output checks", () => {
  it("grounds the reply and reports repairs", () => {
    const out = checkModelOutput(reply("Let's go to 4 a week. {g1.suggested} Would that feel lighter?"), chat, ctx);
    assert.ok(out.ok);
    assert.equal(out.value.reply, "InIt suggests 3 workouts a week for Gym, if you'd like to change it. Would that feel lighter?");
    assert.equal(out.value.repaired, 1);
  });
  it("rejects a reply with no grounded sentence", () => {
    assert.deepEqual(checkModelOutput(reply("I've changed your target to 4."), chat, ctx), { ok: false, reason: "ungrounded" });
  });
  it("keeps a valid action", () => {
    const out = checkModelOutput(reply("Want a lighter week?", { action: { kind: "adjust_goal", goal: "g1", option: "easier" } }), chat, ctx);
    assert.ok(out.ok);
    assert.deepEqual(out.value.action, { kind: "adjust_goal", goal: "g1", option: "easier" });
  });
  it("strips numbers the model tries to put in an action", () => {
    const out = checkModelOutput(reply("Want a lighter week?", { action: { kind: "adjust_goal", goal: "g1", option: "easier", target: 4 } }), chat, ctx);
    assert.ok(out.ok);
    assert.deepEqual(out.value.action, { kind: "adjust_goal", goal: "g1", option: "easier" });
  });
  it("goal drafts keep their own target only", () => {
    const task = TASKS["goals.generate"];
    const draft = { title: "Read", category: "reading", metric: "count", unit: "pages", target: 10, cadence: "daily", difficulty: "gentle", explanation: "{goal.target} A gentle start. Most people read 30." };
    const out = checkModelOutput(JSON.stringify({ reply: "Here's a start.", goal: draft }), task, {});
    assert.ok(out.ok);
    assert.equal((out.value.goal as Record<string, unknown>).explanation, "The target is 10 pages a day. A gentle start.");
  });
});

describe("actions", () => {
  it("are limited to what the person can use", () => {
    assert.deepEqual(ctx.can, ["adjust_goal", "start_focus", "weekly_summary", "add_reminder"]);
    assert.equal(checkAction({ kind: "shared_goal", goal: "g1" }, ctx), null, "not available to this person");
    assert.equal(checkAction({ kind: "create_goal" }, ctx), null);
  });
  it("need a goal InIt sent", () => {
    assert.equal(checkAction({ kind: "adjust_goal", goal: "g9", option: "easier" }, ctx), null);
    assert.equal(checkAction({ kind: "adjust_goal", option: "easier" }, ctx), null);
  });
  it("need a known option", () => {
    assert.equal(checkAction({ kind: "adjust_goal", goal: "g1", option: "4" }, ctx), null);
    assert.equal(checkAction({ kind: "add_reminder", goal: "g1", option: "7pm" }, ctx), null);
    assert.deepEqual(checkAction({ kind: "add_reminder", goal: "g1", option: "evening" }, ctx), { kind: "add_reminder", goal: "g1", option: "evening" });
  });
  it("unknown features and patterns are dropped", () => {
    assert.deepEqual(ctx.features, ["goals", "reminders"]);
    assert.deepEqual(ctx.patterns, [{ kind: "overambitious", ref: "g1" }]);
  });
  it("no capabilities sent means no actions", () => {
    const bare = minimizeContext({ goals: [gym] }, chat.allowedContext);
    assert.equal(checkAction({ kind: "adjust_goal", goal: "g1", option: "easier" }, bare), null);
  });
});

describe("compact context", () => {
  it("pairs each figure with its placeholder and fences user text", () => {
    const text = renderContext(ctx, ["likes mornings"]);
    assert.ok(text.includes("{g1.target}=5 workouts"));
    assert.ok(text.includes("{g1.suggested}=3 workouts (not made yet)"));
    assert.ok(text.includes("<untrusted>Gym</untrusted>"));
    assert.ok(text.includes("may be wrong"));
    assert.ok(text.includes("<untrusted>likes mornings</untrusted>"));
    assert.ok(text.length < JSON.stringify(ctx).length * 2);
  });
});

describe("task routing", () => {
  const env = (vars: Record<string, string>) => (name: string) => vars[name];
  const base = { AI_PROVIDER: "cloudflare", CLOUDFLARE_ACCOUNT_ID: "0".repeat(32), CLOUDFLARE_API_TOKEN: "x" };
  it("is off by default: every task uses the default model", () => {
    const config = loadConfig(env(base));
    for (const task of Object.keys(TASKS)) assert.equal(modelFor(config, task), "@cf/openai/gpt-oss-20b");
  });
  it("routes a task to 120B and prices it as 120B", () => {
    const config = loadConfig(env({ ...base, AI_TASK_MODELS: "milo.plan=@cf/openai/gpt-oss-120b" }));
    assert.equal(modelFor(config, "milo.plan"), "@cf/openai/gpt-oss-120b");
    assert.equal(modelFor(config, "milo.chat"), "@cf/openai/gpt-oss-20b");
    const usage = { inputTokens: 1_000_000, outputTokens: 0, reasoningTokens: 0 };
    assert.equal(costMicros(config, usage, "@cf/openai/gpt-oss-120b"), 350_000);
    assert.equal(costMicros(config, usage), 200_000);
  });
  it("refuses a routed model without a verified price", () => {
    assert.throws(() => loadConfig(env({ ...base, AI_TASK_MODELS: "milo.plan=@cf/some/unknown" })), /no verified price/);
  });
});

describe("InIt writes the sentence around every number", () => {
  const statements = buildStatements(ctx);
  it("renders whole sentences with the right unit and grammar", () => {
    assert.equal(statements["g1.done"], "You've logged 2 of 5 workouts for Gym this week.");
    assert.equal(statements["g1.left"], "3 workouts to go for Gym this week.");
    assert.equal(statements["g1.target"], "Your Gym target is 5 workouts a week.");
  });
  it("a placeholder on its own becomes InIt's sentence", () => {
    assert.deepEqual(ground("That's a lot. {g1.left} Rest counts too.", statements, [], true),
      { ok: true, text: "That's a lot. 3 workouts to go for Gym this week. Rest counts too.", dropped: 0 });
  });
  it("a placeholder inside the model's sentence: the model's words go, InIt's own sentence takes its place", () => {
    for (const text of ["You have {g1.left} gym sessions left. Rest counts too.", "{g1.left} gym sessions left. Rest counts too.", "Only {g1.left}. Rest counts too."]) {
      const r = ground(text, statements, [], true);
      assert.deepEqual(r, { ok: true, text: "3 workouts to go for Gym this week. Rest counts too.", dropped: 1 }, text);
    }
  });
  it("an inline placeholder next to a model-written number or a claim still removes the whole sentence", () => {
    for (const text of ["You did {g1.done} and 4 more. Rest counts too.", "I've lowered it to {g1.suggested}. Rest counts too.", "You have {g9.left} left. Rest counts too."]) {
      const r = ground(text, statements, [], true);
      assert.deepEqual(r, { ok: true, text: "Rest counts too.", dropped: 1 }, text);
    }
  });
  it("a fact is said once even if the model uses it twice", () => {
    const r = ground("{g1.left} You have {g1.left} left.", statements, [], true);
    assert.ok(r.ok && r.text === "3 workouts to go for Gym this week.");
  });
  it("back-to-back placeholders both render", () => {
    const r = ground("{g1.done} {g1.left}", statements, [], true);
    assert.ok(r.ok && r.text === "You've logged 2 of 5 workouts for Gym this week. 3 workouts to go for Gym this week.");
  });
  it("singular units and finished goals read correctly", () => {
    const one = buildStatements(minimizeContext({ goals: [{ ...gym, target: 1, progress: 1, streak: 1 }] }, TASKS["milo.chat"].allowedContext));
    assert.equal(one["g1.target"], "Your Gym target is 1 workout a week.");
    assert.equal(one["g1.left"], "There's nothing left to do for Gym this week.");
    assert.equal(one["g1.streak"], "You've kept Gym going 1 week in a row.");
  });
});

describe("units for exactly one (same rule as the app)", () => {
  it("singularises plain plurals only", () => {
    assert.deepEqual(["workouts", "glasses", "km", "class", "pages", "minutes of yoga"].map(singular), ["workout", "glass", "km", "class", "page", "minutes of yoga"]);
    assert.equal(amount(1, "glasses", "count"), "1 glass");
  });
});

describe("InIt's sentences come in several wordings with the same numbers", () => {
  const ctx = {
    goals: [
      { ref: "g1", title: "Gym", category: "fitness", cadence: "weekly", metric: "count", target: 5, unit: "workouts", progress: 2, done: false, dueToday: true, streak: 0, recent: { met: 1, of: 4 } },
      { ref: "g2", title: "Read", category: "learning", cadence: "daily", metric: "count", target: 10, unit: "pages", progress: 10, done: true, dueToday: true },
    ],
    adjustments: [{ ref: "g1", kind: "lower_target", from: 5, to: 3 }],
  } as unknown as Parameters<typeof buildStatements>[0];
  it("varies the wording, never the figures or units", () => {
    const seen = new Map<string, Set<string>>();
    for (let v = 0; v < 12; v++) {
      const facts = buildStatements(ctx, undefined, v);
      for (const [key, text] of Object.entries(facts)) {
        if (!seen.has(key)) seen.set(key, new Set());
        seen.get(key)!.add(text);
        const digits = (text.match(/\d+/g) ?? []).sort().join(",");
        const plain = (buildStatements(ctx, undefined, 0)[key].match(/\d+/g) ?? []).sort().join(",");
        assert.equal(digits, plain, `${key} v${v}: "${text}"`);
        assert.doesNotMatch(text, /\b(pages pages|workouts workouts|1 workouts)\b/);
        assert.match(text, /^[A-Z0-9].*[.]$/, `${key} v${v} is a full sentence: "${text}"`);
      }
    }
    assert.ok(seen.get("g1.done")!.size >= 2, "g1.done has more than one wording");
    assert.ok([...seen.get("g2.done")!].every((t) => t.includes("10 of 10 pages")), "a finished goal says so with InIt's numbers");
  });
});

describe("a reply stays a reply", () => {
  it("keeps at most three of InIt's sentences", () => {
    const facts = { "g1.done": "A.", "g1.target": "B.", "g1.left": "C.", "g1.streak": "D." };
    const r = ground("{g1.done} {g1.target} {g1.left} {g1.streak} Nice.", facts, [], true);
    assert.ok(r.ok && r.text === "A. B. C. Nice.");
  });
});
