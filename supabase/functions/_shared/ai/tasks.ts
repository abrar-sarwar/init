// The task registry. Each AI feature is a task with its own prompt, output schema, budget, timeout,
// cache policy and context allowance, so features never share one giant prompt or one config.
// Only the tasks listed here can be requested; anything else is rejected before a model is called.
import type { JSONSchema } from "./types.ts";

export const GOAL_CATEGORIES = [
  "fitness", "sports", "education", "programming", "technology", "career", "finance", "creative", "music",
  "reading", "hobby", "personal_projects", "sleep", "wellness", "habit_reduction", "recovery", "relationships", "other",
] as const;

export const CHAT_INTENTS = ["encourage", "celebrate", "nudge", "plan", "reflect", "support", "decline"] as const;
export const CHECKIN_INTENTS = ["nudge", "celebrate", "rest", "plan"] as const;

/**
 * Actions Milo may offer. The app says which are available to this person (`can`), the model picks at most
 * one, and the app builds it from InIt's own data: the model never supplies a number, a time or an id.
 * Every state-changing action is confirmed by the person in a native card. Mirrors `MiloActionKind` (Swift).
 */
export const ACTION_KINDS = ["create_goal", "adjust_goal", "start_focus", "weekly_summary", "add_reminder", "shared_goal", "show_achievements"] as const;
/** The only qualifiers an action may carry; InIt turns them into numbers and times. */
export const ACTION_OPTIONS: Record<string, readonly string[]> = {
  adjust_goal: ["easier", "harder"],
  start_focus: ["short", "standard", "long"],
  add_reminder: ["morning", "midday", "evening"],
};
export const ACTIONS_NEEDING_GOAL = ["adjust_goal", "add_reminder", "shared_goal"];
/** What InIt offers this person, so Milo can explain the app without claiming unfinished features. Mirrors `MiloCapability`. */
export const FEATURES = [
  "goals", "manual_tracking", "automatic_tracking", "daily_commitments", "weekly_commitments", "monthly_commitments",
  "circles", "shared_goals", "focus_sessions", "achievements", "reminders", "preferences", "progress_history",
] as const;
/** Patterns InIt inferred on the device (never sent as free text). Mirrors `MiloPattern.Kind`. */
export const PATTERNS = ["evening_person", "morning_person", "weekend_consistent", "weekday_consistent", "short_focus", "long_focus", "overambitious", "with_friends"] as const;

/** Which parts of the request context a task may see. Everything else is dropped before prompting. */
export type ContextField = "firstName" | "localTime" | "style" | "interests" | "goals" | "today" | "adjustments" | "memories" | "capabilities" | "patterns";

export type TaskDefinition = {
  id: string;
  allowedContext: ContextField[];
  /** Whether the person's free-text message is required. */
  needsMessage: boolean;
  /** Max conversation turns (excluding the current message) passed to the model. */
  historyTurns: number;
  outputSchema: JSONSchema;
  maxOutputTokens: number;
  timeoutMs: number;
  /** Seconds an answer for the same context may be reused; 0 = never cached. */
  cacheSeconds: number;
  /** All tasks need the person's consent to external AI processing. Memory additionally needs memory consent. */
  consent: { externalProcessing: true; memory: boolean };
  reasoning: "minimal" | "low";
  capabilities: { structuredOutput: true };
  /** Fields of the output that are model prose and must pass numerical grounding. */
  groundedFields: string[];
};

const ACTION_SCHEMA: JSONSchema = {
  type: "object",
  properties: {
    kind: { type: "string", enum: ACTION_KINDS },
    goal: { type: "string", maxLength: 3 },
    option: { type: "string", maxLength: 10 },
  },
  required: ["kind"],
};

const CHAT_SCHEMA: JSONSchema = {
  type: "object",
  properties: {
    reply: { type: "string", minLength: 1, maxLength: 420 },
    intent: { type: "string", enum: CHAT_INTENTS },
    action: ACTION_SCHEMA,
  },
  required: ["reply", "intent"],
};

const CHECKIN_SCHEMA: JSONSchema = {
  type: "object",
  properties: {
    line: { type: "string", minLength: 1, maxLength: 180 },
    intent: { type: "string", enum: CHECKIN_INTENTS },
  },
  required: ["line", "intent"],
};

export const GOAL_SCHEMA: JSONSchema = {
  type: "object",
  properties: {
    title: { type: "string", minLength: 1, maxLength: 60 },
    category: { type: "string", enum: GOAL_CATEGORIES },
    description: { type: "string", maxLength: 220 },
    metric: { type: "string", enum: ["count", "duration", "quantity", "completion"] },
    unit: { type: "string", minLength: 1, maxLength: 24 },
    target: { type: "number", minimum: 0.1, maximum: 100000 },
    cadence: { type: "string", enum: ["daily", "weekly", "monthly"] },
    difficulty: { type: "string", enum: ["gentle", "steady", "stretch"] },
    milestone: { type: "string", maxLength: 90 },
    explanation: { type: "string", maxLength: 240 },
  },
  required: ["title", "category", "metric", "unit", "target", "cadence", "difficulty", "explanation"],
};

const GOAL_GENERATE_SCHEMA: JSONSchema = {
  type: "object",
  properties: {
    reply: { type: "string", minLength: 1, maxLength: 320 },
    goal: GOAL_SCHEMA,
  },
  required: ["reply"],
};

export const TASKS: Record<string, TaskDefinition> = {
  "milo.chat": {
    id: "milo.chat",
    allowedContext: ["firstName", "localTime", "style", "interests", "goals", "today", "adjustments", "memories", "capabilities", "patterns"],
    needsMessage: true,
    historyTurns: 6,
    outputSchema: CHAT_SCHEMA,
    maxOutputTokens: 256,
    timeoutMs: 12_000,
    cacheSeconds: 0,
    consent: { externalProcessing: true, memory: false },
    reasoning: "minimal",
    capabilities: { structuredOutput: true },
    groundedFields: ["reply"],
  },
  // Planning across several goals or competing commitments. Same contract as chat; a candidate for a larger
  // model through AI_TASK_MODELS (off by default).
  "milo.plan": {
    id: "milo.plan",
    allowedContext: ["firstName", "localTime", "style", "goals", "today", "adjustments", "memories", "capabilities", "patterns"],
    needsMessage: true,
    historyTurns: 4,
    outputSchema: CHAT_SCHEMA,
    maxOutputTokens: 320,
    timeoutMs: 15_000,
    cacheSeconds: 0,
    consent: { externalProcessing: true, memory: false },
    reasoning: "low",
    capabilities: { structuredOutput: true },
    groundedFields: ["reply"],
  },
  "milo.daily_checkin": {
    id: "milo.daily_checkin",
    allowedContext: ["firstName", "localTime", "style", "goals", "today"],
    needsMessage: false,
    historyTurns: 0,
    outputSchema: CHECKIN_SCHEMA,
    maxOutputTokens: 128,
    timeoutMs: 8_000,
    cacheSeconds: 6 * 3600,
    consent: { externalProcessing: true, memory: false },
    reasoning: "minimal",
    capabilities: { structuredOutput: true },
    groundedFields: ["line"],
  },
  "goals.generate": {
    id: "goals.generate",
    // The person's existing goals are not needed to draft a new one; interests and style are.
    allowedContext: ["firstName", "style", "interests"],
    needsMessage: true,
    historyTurns: 2,
    outputSchema: GOAL_GENERATE_SCHEMA,
    maxOutputTokens: 384,
    timeoutMs: 12_000,
    cacheSeconds: 0,
    consent: { externalProcessing: true, memory: false },
    reasoning: "low",
    capabilities: { structuredOutput: true },
    groundedFields: ["reply"],
  },
};

/** Registered for planning only; requesting them is rejected until implemented. See docs/ai/development-roadmap.md. */
export const PLANNED_TASKS = [
  "milo.progress_feedback", "goals.adjust", "goals.explain_progress", "circles.match_goals",
  "circles.suggest_challenge", "focus.generate_plan", "focus.session_summary", "memory.extract",
] as const;
