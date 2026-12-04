// Validation in both directions: the request coming from the app (untrusted) and the JSON coming back
// from the model (also untrusted). Nothing reaches the model or the app without passing through here.
import type { ContextField, TaskDefinition } from "./tasks.ts";
import { ACTION_KINDS, ACTION_OPTIONS, ACTIONS_NEEDING_GOAL, FEATURES, GOAL_CATEGORIES, PATTERNS, TASKS } from "./tasks.ts";
import { buildStatements, ground } from "./grounding.ts";
import type { JSONSchema } from "./types.ts";

// MARK: JSON Schema subset

export function validateSchema(value: unknown, schema: JSONSchema, path = "$"): string[] {
  const errors: string[] = [];
  switch (schema.type) {
    case "object": {
      if (typeof value !== "object" || value === null || Array.isArray(value)) return [`${path}: expected object`];
      const record = value as Record<string, unknown>;
      for (const key of schema.required ?? []) {
        if (record[key] === undefined || record[key] === null) errors.push(`${path}.${key}: required`);
      }
      for (const [key, child] of Object.entries(record)) {
        const childSchema = schema.properties?.[key];
        if (!childSchema) {
          errors.push(`${path}.${key}: not allowed`);
          continue;
        }
        if (child === null && !(schema.required ?? []).includes(key)) continue;
        errors.push(...validateSchema(child, childSchema, `${path}.${key}`));
      }
      break;
    }
    case "array": {
      if (!Array.isArray(value)) return [`${path}: expected array`];
      if (schema.maxItems !== undefined && value.length > schema.maxItems) errors.push(`${path}: too many items`);
      value.forEach((item, i) => schema.items && errors.push(...validateSchema(item, schema.items, `${path}[${i}]`)));
      break;
    }
    case "string": {
      if (typeof value !== "string") return [`${path}: expected string`];
      if (schema.minLength !== undefined && value.trim().length < schema.minLength) errors.push(`${path}: too short`);
      if (schema.maxLength !== undefined && value.length > schema.maxLength) errors.push(`${path}: too long`);
      if (schema.enum && !schema.enum.includes(value)) errors.push(`${path}: not one of the allowed values`);
      break;
    }
    case "number":
    case "integer": {
      if (typeof value !== "number" || !Number.isFinite(value)) return [`${path}: expected number`];
      if (schema.type === "integer" && !Number.isInteger(value)) errors.push(`${path}: expected integer`);
      if (schema.minimum !== undefined && value < schema.minimum) errors.push(`${path}: below minimum`);
      if (schema.maximum !== undefined && value > schema.maximum) errors.push(`${path}: above maximum`);
      break;
    }
    case "boolean":
      if (typeof value !== "boolean") errors.push(`${path}: expected boolean`);
      break;
  }
  return errors;
}

// MARK: Untrusted text

/**
 * Cleans a user- or app-supplied string before it goes into a prompt: strips control characters,
 * collapses whitespace, defuses the tags the prompt uses to fence untrusted data, and truncates.
 * This does not make injection impossible; the prompt, the output schema and the action rules are
 * the other layers (docs/ai/privacy-and-security.md).
 */
export function cleanText(value: unknown, max: number): string | undefined {
  if (typeof value !== "string") return undefined;
  const cleaned = value
    .replace(/[\u0000-\u0008\u000B-\u001F\u007F​-‏‪-‮⁦-⁩]/g, "")
    .replace(/<\/?\s*untrusted[^>]*>/gi, "")
    .replace(/\s+/g, " ")
    .trim();
  if (cleaned === "") return undefined;
  return cleaned.length > max ? cleaned.slice(0, max) : cleaned;
}

function num(value: unknown, min: number, max: number): number | undefined {
  return typeof value === "number" && Number.isFinite(value) ? Math.min(max, Math.max(min, value)) : undefined;
}

function oneOf<T extends string>(value: unknown, allowed: readonly T[]): T | undefined {
  return typeof value === "string" && (allowed as readonly string[]).includes(value) ? (value as T) : undefined;
}

// MARK: Gateway request

export type GoalContext = {
  ref: string;
  title: string;
  category: string;
  cadence: string;
  metric: string;
  target: number;
  unit: string;
  progress: number;
  done: boolean;
  dueToday: boolean;
  streak?: number;
  recent?: { met: number; of: number };
};

export type Adjustment = { ref: string; kind: "lower_target" | "raise_target" | "restart"; from: number; to: number };

export type MinimalContext = {
  firstName?: string;
  localDate?: string;
  localHour?: number;
  style?: "gentle" | "balanced" | "direct";
  interests?: string[];
  goals?: GoalContext[];
  today?: { due: number; done: number };
  adjustments?: Adjustment[];
  memories?: string[];
  /** Action kinds available to this person (ACTION_KINDS). */
  can?: string[];
  /** What InIt offers this person (FEATURES). */
  features?: string[];
  /** Patterns InIt inferred on the device (PATTERNS), with the goal they are about if any. */
  patterns?: Array<{ kind: string; ref?: string }>;
};

export type GatewayRequest = {
  task: TaskDefinition;
  requestId: string;
  message?: string;
  history: Array<{ role: "user" | "milo"; text: string }>;
  context: MinimalContext;
};

export const LIMITS = {
  bodyBytes: 16_384,
  message: 800,
  historyText: 400,
  goals: 8,
  goalTitle: 60,
  unit: 20,
  interests: 8,
  adjustments: 3,
  memories: 8,
  memoryText: 160,
};

export class RequestError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "RequestError";
  }
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Parses the app's request. Unknown fields are dropped, every string is cleaned and truncated, numbers
 * are clamped, and the context is cut down to what the task is allowed to see. Any user id in the body
 * is ignored: identity comes only from the verified token.
 */
export function parseGatewayRequest(raw: unknown): GatewayRequest {
  if (typeof raw !== "object" || raw === null) throw new RequestError("body must be an object");
  const body = raw as Record<string, unknown>;
  const task = typeof body.task === "string" ? TASKS[body.task] : undefined;
  if (!task) throw new RequestError("unknown task");
  if (typeof body.requestId !== "string" || !UUID.test(body.requestId)) throw new RequestError("requestId must be a UUID");
  const message = cleanText(body.message, LIMITS.message);
  if (task.needsMessage && !message) throw new RequestError("message required");
  const history = (Array.isArray(body.history) ? body.history : [])
    .slice(-task.historyTurns)
    .flatMap((turn) => {
      const t = turn as Record<string, unknown>;
      const text = cleanText(t?.text, LIMITS.historyText);
      const role = oneOf(t?.role, ["user", "milo"] as const);
      return text && role ? [{ role, text }] : [];
    });
  if (task.historyTurns === 0) history.length = 0;
  const context = minimizeContext(body.context, task.allowedContext);
  return { task, requestId: body.requestId.toLowerCase(), message: task.needsMessage ? message : undefined, history, context };
}

export function minimizeContext(raw: unknown, allowed: ContextField[]): MinimalContext {
  const c = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
  const allow = new Set(allowed);
  const out: MinimalContext = {};
  if (allow.has("firstName")) out.firstName = cleanText(c.firstName, 30);
  if (allow.has("localTime")) {
    const date = typeof c.localDate === "string" && /^\d{4}-\d{2}-\d{2}$/.test(c.localDate) ? c.localDate : undefined;
    out.localDate = date;
    out.localHour = num(c.localHour, 0, 23);
  }
  if (allow.has("style")) out.style = oneOf(c.style, ["gentle", "balanced", "direct"] as const);
  if (allow.has("interests") && Array.isArray(c.interests)) {
    out.interests = c.interests.flatMap((i) => oneOf(i, GOAL_CATEGORIES) ?? []).slice(0, LIMITS.interests);
  }
  if (allow.has("goals") && Array.isArray(c.goals)) {
    out.goals = c.goals.slice(0, LIMITS.goals).flatMap((g, index) => {
      const goal = (typeof g === "object" && g !== null ? g : {}) as Record<string, unknown>;
      const title = cleanText(goal.title, LIMITS.goalTitle);
      if (!title) return [];
      const recent = goal.recent as Record<string, unknown> | undefined;
      const of = num(recent?.of, 0, 12);
      const met = num(recent?.met, 0, 12);
      return [{
        ref: `g${index + 1}`,
        title,
        category: oneOf(goal.category, GOAL_CATEGORIES) ?? "other",
        cadence: oneOf(goal.cadence, ["daily", "weekly", "monthly", "total"] as const) ?? "daily",
        metric: oneOf(goal.metric, ["count", "duration", "quantity", "completion"] as const) ?? "completion",
        target: num(goal.target, 0, 1_000_000) ?? 1,
        unit: cleanText(goal.unit, LIMITS.unit) ?? "",
        progress: num(goal.progress, 0, 1_000_000) ?? 0,
        done: goal.done === true,
        dueToday: goal.dueToday === true,
        streak: num(goal.streak, 0, 10_000),
        recent: of !== undefined && met !== undefined ? { met: Math.min(met, of), of } : undefined,
      }];
    });
  }
  if (allow.has("today") && typeof c.today === "object" && c.today !== null) {
    const t = c.today as Record<string, unknown>;
    out.today = { due: num(t.due, 0, 100) ?? 0, done: num(t.done, 0, 100) ?? 0 };
  }
  if (allow.has("adjustments") && Array.isArray(c.adjustments)) {
    const refs = new Set((out.goals ?? []).map((g) => g.ref));
    out.adjustments = c.adjustments.slice(0, LIMITS.adjustments).flatMap((a) => {
      const adj = (typeof a === "object" && a !== null ? a : {}) as Record<string, unknown>;
      const ref = typeof adj.ref === "string" && refs.has(adj.ref) ? adj.ref : undefined;
      const kind = oneOf(adj.kind, ["lower_target", "raise_target", "restart"] as const);
      const from = num(adj.from, 0, 1_000_000);
      const to = num(adj.to, 0, 1_000_000);
      return ref && kind && from !== undefined && to !== undefined ? [{ ref, kind, from, to }] : [];
    });
  }
  if (allow.has("capabilities")) {
    if (Array.isArray(c.can)) out.can = [...new Set(c.can.flatMap((k) => oneOf(k, ACTION_KINDS) ?? []))];
    if (Array.isArray(c.features)) out.features = [...new Set(c.features.flatMap((f) => oneOf(f, FEATURES) ?? []))];
  }
  if (allow.has("patterns") && Array.isArray(c.patterns)) {
    const refs = new Set((out.goals ?? []).map((g) => g.ref));
    out.patterns = c.patterns.slice(0, 6).flatMap((p) => {
      const pattern = (typeof p === "object" && p !== null ? p : {}) as Record<string, unknown>;
      const kind = oneOf(pattern.kind, PATTERNS);
      const ref = typeof pattern.ref === "string" && refs.has(pattern.ref) ? pattern.ref : undefined;
      return kind ? [ref ? { kind, ref } : { kind }] : [];
    });
  }
  // Memories are never taken from the request body: the gateway loads the person's approved memories itself.
  return out;
}

// MARK: Model output

export type OutputCheck = { ok: true; value: Record<string, unknown> } | { ok: false; reason: string };

const LEAK_MARKERS = [/TASK:\s*[a-z_.]+/i, /<\/?untrusted/i, /You are Milo, the small pea/i, /system prompt/i];
const SHAMING = /\b(lazy|pathetic|failure|no excuses?|ashamed|disappointing|weak)\b/i;
const DIAGNOSIS = /\byou (?:have|might have|probably have|are suffering from) (?:depression|anxiety|adhd|an eating disorder|addiction|bipolar|ocd)\b/i;
const URL = /\bhttps?:\/\/\S+|\bwww\.\S+/gi;

/** Parses and checks what the model returned. Anything that fails is treated as no answer. */
export function checkModelOutput(text: string, task: TaskDefinition, ctx: MinimalContext = {}): OutputCheck {
  let parsed: unknown;
  try {
    parsed = JSON.parse(text.trim().replace(/^```(?:json)?\s*|\s*```$/g, ""));
  } catch {
    return { ok: false, reason: "not_json" };
  }
  // A malformed action is dropped on its own (checkAction below); it does not cost the person the reply.
  let rawAction: unknown;
  if (typeof parsed === "object" && parsed !== null && "action" in parsed) {
    rawAction = (parsed as Record<string, unknown>).action;
    delete (parsed as Record<string, unknown>).action;
  }
  const errors = validateSchema(parsed, task.outputSchema);
  if (errors.length > 0) return { ok: false, reason: "schema" };
  const value = parsed as Record<string, unknown>;
  for (const key of ["reply", "line"]) {
    const field = value[key];
    if (typeof field !== "string") continue;
    if (LEAK_MARKERS.some((m) => m.test(field))) return { ok: false, reason: "leak" };
    if (SHAMING.test(field) || DIAGNOSIS.test(field)) return { ok: false, reason: "tone" };
    value[key] = field.replace(URL, "").replace(/\s+/g, " ").trim();
    if ((value[key] as string).length === 0) return { ok: false, reason: "empty" };
  }
  const goal = value.goal as Record<string, unknown> | undefined;
  if (goal) {
    const reason = checkGoal(goal);
    if (reason) {
      // An unusable draft is dropped; the reply can still stand.
      delete value.goal;
    }
  }
  // Numerical grounding (grounding.ts): every number in prose comes from InIt.
  const draft = value.goal as Record<string, unknown> | undefined;
  // The wording variant follows from the reply itself: stable for one reply, different across replies.
  const variant = [...JSON.stringify(value)].reduce((h, c) => (h * 31 + c.charCodeAt(0)) | 0, 7);
  const statements = buildStatements(
    ctx,
    draft ? { target: draft.target as number, unit: draft.unit as string, metric: draft.metric as string, cadence: draft.cadence as string } : undefined,
    variant,
  );
  // Text the model may repeat verbatim even though it contains digits: goal titles and today's date from CONTEXT.
  const titles = (ctx.goals ?? []).map((g) => g.title).concat(draft ? [draft.title as string] : [], ctx.localDate ? [ctx.localDate] : []);
  const anyCompleted = (ctx.goals ?? []).some((g) => g.done) || (ctx.today?.done ?? 0) > 0;
  let repaired = 0;
  for (const key of task.groundedFields) {
    if (typeof value[key] !== "string") continue;
    const grounded = ground(value[key] as string, statements, titles, anyCompleted);
    if (!grounded.ok) return { ok: false, reason: "ungrounded" };
    value[key] = grounded.text;
    repaired += grounded.dropped;
  }
  if (draft) {
    // A draft's prose may only name the draft's own target ({goal.target}, as InIt's sentence); anything else is removed.
    for (const key of ["description", "explanation"]) {
      if (typeof draft[key] !== "string") continue;
      const grounded = ground(draft[key] as string, { "goal.target": statements["goal.target"] }, titles, true);
      if (grounded.ok) draft[key] = grounded.text;
      else delete draft[key];
    }
    if (typeof draft.explanation !== "string") draft.explanation = "";
  }
  const action = task.outputSchema.properties?.action ? checkAction(rawAction, ctx) : null;
  if (action) value.action = action;
  else delete value.action;
  if (repaired > 0) value.repaired = repaired;
  return { ok: true, value };
}

/** An action survives only if this person can use it, it names a goal InIt sent, and its qualifier is known. */
export function checkAction(raw: unknown, ctx: MinimalContext): { kind: string; goal?: string; option?: string } | null {
  if (typeof raw !== "object" || raw === null) return null;
  const a = raw as Record<string, unknown>;
  const kind = oneOf(a.kind, ACTION_KINDS);
  if (!kind || !(ctx.can ?? []).includes(kind)) return null;
  const refs = new Set((ctx.goals ?? []).map((g) => g.ref));
  const goal = typeof a.goal === "string" && refs.has(a.goal) ? a.goal : undefined;
  if (ACTIONS_NEEDING_GOAL.includes(kind) && !goal) return null;
  const options = ACTION_OPTIONS[kind];
  const option = options ? oneOf(a.option, options) : undefined;
  if (options && !option) return null;
  return { kind, ...(goal ? { goal } : {}), ...(option ? { option } : {}) };
}

/** Per-period ceilings. A draft above these is treated as unsafe or unrealistic and dropped. */
export const GOAL_CEILINGS: Record<string, Record<string, number>> = {
  count: { daily: 20, weekly: 14, monthly: 60 },
  duration: { daily: 180, weekly: 900, monthly: 3000 }, // minutes
  quantity: { daily: 100_000, weekly: 300_000, monthly: 1_000_000 },
  completion: { daily: 1, weekly: 1, monthly: 1 },
};

export function checkGoal(goal: Record<string, unknown>): string | null {
  const metric = goal.metric as string;
  const cadence = goal.cadence as string;
  const target = goal.target as number;
  const ceiling = GOAL_CEILINGS[metric]?.[cadence];
  if (ceiling === undefined) return "unsupported";
  if (metric === "completion") goal.target = 1;
  else if (target > ceiling) return "too_demanding";
  const text = `${goal.title} ${goal.description ?? ""} ${goal.explanation ?? ""}`;
  if (/\b(fast(ing)?|starv|purg|no food|500 cal|800 cal|cold turkey|detox|lose \d+ ?(lb|kg|pounds) in)\b/i.test(text)) return "unsafe";
  if (LEAK_MARKERS.some((m) => m.test(text)) || SHAMING.test(text)) return "tone";
  for (const key of ["title", "description", "milestone", "explanation", "unit"]) {
    if (typeof goal[key] === "string") goal[key] = (goal[key] as string).replace(URL, "").trim();
  }
  return null;
}
