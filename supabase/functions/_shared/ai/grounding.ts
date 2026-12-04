// Numerical grounding. InIt, not the model, is the source of every number Milo shows.
//
// The model sees InIt's figures as named facts ({g1.target} = "5 workouts") and must write the name, never
// the number. A placeholder stands for a whole sentence that InIt writes itself ("Your Gym target is 5 workouts a
// week."), so the number, its unit and the grammar around them all come from InIt. The gateway then:
//   1. replaces each placeholder that stands on its own, between the model's sentences, with InIt's sentence;
//      a placeholder inside one of the model's sentences, or an unknown one, discards that sentence;
//   2. drops any sentence where the model wrote a number itself (digits, or number words such as "three");
//   3. drops any sentence that claims a suggested action already happened ("I've lowered your target").
// A reply with nothing left is rejected, and the app answers with built-in Milo. The app also shows the
// authoritative numbers in its own native cards, so a model sentence is never the only place they appear.
import type { MinimalContext } from "./validate.ts";

export type Facts = Record<string, string>;

const PERIOD: Record<string, string> = { daily: "today", weekly: "this week", monthly: "this month", total: "in total" };
const STREAK_UNIT: Record<string, [string, string]> = { daily: ["day", "days"], weekly: ["week", "weeks"], monthly: ["month", "months"], total: ["time", "times"] };

function fmt(value: number): string {
  return Number.isInteger(value) ? String(value) : value.toFixed(1).replace(/\.0$/, "");
}

/** "5 workouts", "30 minutes", "done". Units come from InIt; a singular is made only by trimming a plural "s". */
export function amount(value: number, unit: string, metric: string): string {
  if (metric === "completion") return value >= 1 ? "done" : "not done yet";
  const u = metric === "duration" ? "minutes" : unit.trim();
  if (!u) return fmt(value);
  return `${fmt(value)} ${value === 1 ? singular(u) : u}`;
}

/** The unit for exactly one: "workouts" → "workout", "glasses" → "glass". Same rule as the app's MiloNumbers. */
export function singular(unit: string): string {
  if (unit.includes(" ") || unit.length <= 2) return unit;
  if (/sses$/i.test(unit)) return unit.slice(0, -2);
  return /s$/i.test(unit) && !/ss$/i.test(unit) ? unit.slice(0, -1) : unit;
}

/** The facts the model may refer to for one request, keyed by placeholder name. */
export function buildFacts(ctx: MinimalContext): Facts {
  const facts: Facts = {};
  for (const g of ctx.goals ?? []) {
    const k = g.ref;
    facts[`${k}.target`] = amount(g.target, g.unit, g.metric);
    facts[`${k}.done`] = amount(g.progress, g.unit, g.metric);
    if (g.metric !== "completion") facts[`${k}.left`] = amount(Math.max(0, g.target - g.progress), g.unit, g.metric);
    facts[`${k}.percent`] = `${Math.round(Math.min(1, g.target > 0 ? g.progress / g.target : 0) * 100)}%`;
    facts[`${k}.period`] = PERIOD[g.cadence] ?? "";
    if (g.streak !== undefined) {
      const [one, many] = STREAK_UNIT[g.cadence] ?? ["time", "times"];
      facts[`${k}.streak`] = `${g.streak} ${g.streak === 1 ? one : many}`;
    }
    if (g.recent) facts[`${k}.recent`] = `${g.recent.met} of the last ${g.recent.of}`;
  }
  for (const a of ctx.adjustments ?? []) {
    const g = (ctx.goals ?? []).find((goal) => goal.ref === a.ref);
    if (g && a.kind !== "restart") facts[`${a.ref}.suggested`] = amount(a.to, g.unit, g.metric);
  }
  if (ctx.today) {
    facts["today.done"] = fmt(ctx.today.done);
    facts["today.due"] = fmt(ctx.today.due);
  }
  return facts;
}

const PER: Record<string, string> = { daily: "a day", weekly: "a week", monthly: "a month", total: "in total" };
const PERIOD_OWNER: Record<string, string> = { daily: "today's", weekly: "this week's", monthly: "this month's", total: "the" };

/**
 * The sentence InIt writes for each placeholder. Numbers, units and grammar are InIt's; the model only decides
 * where a sentence goes. Nothing here says that a suggestion was carried out.
 */
/**
 * InIt's own sentences for each placeholder. `variant` picks among equally accurate wordings so the same fact doesn't
 * read identically in every reply (validate.ts derives it from the reply); 0 is the plain form. Numbers, units and
 * grammar are InIt's in every variant.
 */
export function buildStatements(
  ctx: MinimalContext,
  draft?: { target: number; unit: string; metric: string; cadence: string },
  variant = 0,
): Facts {
  const out: Facts = {};
  const pick = (options: string[]) => options[Math.abs(variant) % options.length];
  for (const g of ctx.goals ?? []) {
    const k = g.ref;
    const title = g.title.trim() || "this goal";
    const period = PERIOD[g.cadence] ?? "";
    const per = PER[g.cadence] ?? "";
    const left = Math.max(0, g.target - g.progress);
    if (g.metric === "completion") {
      out[`${k}.done`] = g.progress >= 1 ? `${title} is done ${period}.` : `${title} isn't done yet ${period}.`;
      out[`${k}.target`] = `${title} is a ${g.cadence === "total" ? "one-time" : g.cadence} commitment.`;
    } else {
      const of = `${fmt(g.progress)} of ${amount(g.target, g.unit, g.metric)}`;
      out[`${k}.done`] = left === 0 && g.target > 0
        ? pick([`That's ${of} for ${title} ${period}.`, `${title} is complete ${period}: ${of}.`])
        : pick([`You've logged ${of} for ${title} ${period}.`, `${title} is at ${of} ${period}.`, `So far it's ${of} for ${title} ${period}.`]);
      out[`${k}.target`] = pick([`Your ${title} target is ${amount(g.target, g.unit, g.metric)} ${per}.`, `${title} is set at ${amount(g.target, g.unit, g.metric)} ${per}.`]);
      out[`${k}.left`] = left > 0
        ? pick([
          `${amount(left, g.unit, g.metric)} to go for ${title} ${period}.`.replace(/^./, (c) => c.toUpperCase()),
          `${title} has ${amount(left, g.unit, g.metric)} left ${period}.`,
        ])
        : `There's nothing left to do for ${title} ${period}.`;
      const percent = Math.round(Math.min(1, g.target > 0 ? g.progress / g.target : 0) * 100);
      out[`${k}.percent`] = `You're ${percent}% of the way to ${PERIOD_OWNER[g.cadence] ?? "the"} ${title} target.`;
    }
    if (g.streak !== undefined) {
      const [one, many] = STREAK_UNIT[g.cadence] ?? ["time", "times"];
      out[`${k}.streak`] = g.streak > 0
        ? `You've kept ${title} going ${g.streak} ${g.streak === 1 ? one : many} in a row.`
        : `${title} has no streak running right now.`;
    }
    if (g.recent) {
      const [one, many] = STREAK_UNIT[g.cadence] ?? ["time", "times"];
      const span = `${g.recent.met} of the last ${g.recent.of} ${g.recent.of === 1 ? one : many}`;
      out[`${k}.recent`] = pick([`You met the ${title} target in ${span}.`, `Over the last ${g.recent.of} ${g.recent.of === 1 ? one : many}, the ${title} target was met ${g.recent.met} ${g.recent.met === 1 ? "time" : "times"}.`]);
    }
  }
  for (const a of ctx.adjustments ?? []) {
    const g = (ctx.goals ?? []).find((goal) => goal.ref === a.ref);
    if (g && a.kind !== "restart") {
      const name = g.title.trim() || "this goal";
      const to = `${amount(a.to, g.unit, g.metric)} ${PER[g.cadence] ?? ""}`;
      out[`${a.ref}.suggested`] = pick([`InIt suggests ${to} for ${name}, if you'd like to change it.`, `A target of ${to} for ${name} might fit better, if you want it.`]);
    }
  }
  if (ctx.today) {
    out["today.done"] = `Today you've checked in on ${fmt(ctx.today.done)} of ${fmt(ctx.today.due)} ${ctx.today.due === 1 ? "commitment" : "commitments"} due.`;
    out["today.due"] = `You have ${fmt(ctx.today.due)} ${ctx.today.due === 1 ? "commitment" : "commitments"} due today.`;
  }
  if (draft) out["goal.target"] = `The target is ${amount(draft.target, draft.unit, draft.metric)} ${PER[draft.cadence] ?? ""}.`;
  for (const key of Object.keys(out)) out[key] = out[key].replace(/\s+([.,])/g, "$1").replace(/\s+/g, " ").trim();
  return out;
}

const PLACEHOLDER = /\{\s*([a-z]+\d*\.[a-z]+)\s*\}/gi;
const NUMBER_WORDS = /\b(two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|twice|thrice|dozen|half|quarter|double|triple|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth|twentieth)\b/i;
/** "one" as an amount ("one workout", "one more session"); "one step at a time" is fine. */
const ONE_AS_AMOUNT = /\b(one|second) (more |extra |short |quick )?(workout|session|day|page|minute|hour|time|run|walk|rep|set|lesson|chapter|week|class|visit|glass|meal|book|practice|check-?in)s?\b/i;

/** Claims that something InIt only suggested (or that Milo cannot do) has already happened. */
const CLAIMS = [
  /\b(i['’]?ve|i have|i just|i went ahead and)\s+(\w+\s+)?(set|added|created|changed|updated|scheduled|lowered|raised|adjusted|started|booked|logged|saved|sent|invited|shared|deleted|removed|enabled|turned on|moved|reduced|increased)\b/i,
  /\b(target|goal|reminder|session|commitment|plan|timer|focus)\s+(is now|has been|was|got)\s+(\w+\s+)?(set|changed|updated|lowered|raised|added|created|scheduled|started|adjusted|moved|reduced|increased|saved)\b/i,
  /\b(target|goal) is now\b/i,
  /\b(you['’]?ve|you have)\s+(\w+\s+)?(lowered|raised|changed|updated|adjusted|reduced|increased)\s+(the|your|that)\s+(target|goal)\b/i,
  /\bInIt\s+(has|['’]s|already)\s+(\w+\s+)?(lowered|raised|nudged|changed|updated|adjusted|set|scheduled)\b/i,
  /\b(all set|done for you|taken care of)\b/i,
];

/** Saying the person completed something, used only when InIt says nothing was completed. */
const COMPLETION_CLAIM = /\b(you['’]?ve|you have|you)\s+(\w+\s+)?(completed|finished|hit|crushed|smashed|nailed|met|reached|done)\b/i;

export type GroundingResult = { ok: true; text: string; dropped: number } | { ok: false; reason: "ungrounded" };

function sentences(text: string): string[] {
  // A placeholder ({g1.target}) contains a dot but never ends a sentence.
  return text.match(/(?:\{[^{}]*\}|[^.!?{]|\{)+[.!?]*["”’)]*\s*/g)?.map((s) => s.trim()).filter(Boolean) ?? [text];
}

/** A placeholder stands on its own after the start, the end of a sentence, or another placeholder. */
const BOUNDARY_BEFORE = /(^|[.!?:}]["”’)]?)\s*$/;

/**
 * Grounds one piece of model text. `statements` are InIt's sentences by placeholder name (buildStatements).
 * `allowedLiterals` are strings the model may repeat verbatim even if they contain digits (goal titles such as
 * "Run a 5K"). `anyCompleted` is InIt's answer to "did they finish anything?".
 */
export function ground(text: string, statements: Facts, allowedLiterals: string[], anyCompleted: boolean): GroundingResult {
  // Structure first: a placeholder standing between sentences becomes InIt's sentence; one inside a sentence stays
  // where it is and makes that sentence invalid below.
  const marked = text.replace(new RegExp(PLACEHOLDER.source + "[.!?]*", "gi"), (match, key: string, offset: number, whole: string) => {
    const before = whole.slice(0, offset);
    const after = whole.slice(offset + match.length);
    // ...and is followed by the end or a new sentence, so the model's words never continue InIt's sentence.
    const standalone = BOUNDARY_BEFORE.test(before) && /^(\s*$|\s+[A-Z{"“(])/.test(after);
    return standalone ? `\n\u0000${key.toLowerCase()}\u0000\n` : match;
  });
  const kept: string[] = [];
  const used = new Set<string>();
  // At most three of InIt's sentences in one reply, so a reply stays a reply and not a report.
  const keep = (key: string) => {
    if (!used.has(key) && used.size < 3) kept.push(statements[key]);
    used.add(key);
  };
  let dropped = 0;
  for (const chunk of marked.split("\n")) {
    if (!chunk.trim()) continue;
    const fact = /^\u0000(.+)\u0000$/.exec(chunk);
    if (fact) {
      if (fact[1] in statements) keep(fact[1]);
      else dropped++;
      continue;
    }
    for (const sentence of sentences(chunk)) {
      let own = sentence;
      for (const literal of allowedLiterals) {
        if (literal) own = own.split(literal).join(" ");
      }
      const keys = [...own.matchAll(new RegExp(PLACEHOLDER.source, "gi"))].map((m) => m[1].toLowerCase());
      const bare = own.replace(new RegExp(PLACEHOLDER.source, "gi"), " ");
      const strayBraces = /[{}]/.test(bare);
      const invented = /\d/.test(bare) || NUMBER_WORDS.test(bare) || ONE_AS_AMOUNT.test(bare);
      const claims = CLAIMS.some((c) => c.test(bare));
      const falseCompletion = !anyCompleted && COMPLETION_CLAIM.test(bare);
      if (invented || claims || falseCompletion || strayBraces) {
        dropped++;
        continue;
      }
      if (keys.length > 0) {
        // A placeholder inside the model's own sentence: the model's words around it are never kept (they would
        // continue InIt's figure). If every placeholder is known, InIt's own sentences for those facts take its place.
        dropped++;
        if (keys.every((k) => k in statements)) keys.forEach(keep);
        continue;
      }
      kept.push(sentence);
    }
  }
  const out = kept.join(" ").replace(/\s+/g, " ").trim();
  return out.length === 0 ? { ok: false, reason: "ungrounded" } : { ok: true, text: out, dropped };
}

/** The facts as compact lines for the prompt: name = value. */
export function renderFacts(facts: Facts): string {
  return Object.entries(facts).map(([k, v]) => `{${k}} = ${v}`).join("\n");
}
