// A deterministic provider for tests, local development and demos. No network. It answers each
// task with fixed, schema-valid JSON built only from what it was sent, so the whole pipeline
// (context, prompt, validation, usage) runs exactly as it does with a real model.
import type { AIProvider, ProviderRequest, ProviderResult } from "../types.ts";
import { ProviderError } from "../types.ts";

export type MockBehavior = "normal" | "timeout" | "quota" | "unavailable" | "malformed" | "blocked" | "injection_echo";

/** Rough token count used for mock usage reporting (about four characters per token). */
export function approximateTokens(text: string): number {
  return Math.max(1, Math.ceil(text.length / 4));
}

function taskOf(system: string): string {
  return /^TASK: ([a-z_.]+)/m.exec(system)?.[1] ?? "milo.chat";
}

function lastUserText(request: ProviderRequest): string {
  return [...request.turns].reverse().find((t) => t.role === "user")?.text ?? "";
}

function mockAnswer(task: string, request: ProviderRequest): unknown {
  const input = lastUserText(request);
  switch (task) {
    case "goals.generate": {
      const running = /run|5k|jog/i.test(input);
      const quitting = /vap|smok|nicotine|quit/i.test(input);
      if (quitting) {
        return {
          reply: "That's a big one, and a good one. Here's a simple daily check-in you can start with.",
          goal: {
            title: "Nicotine-free today",
            category: "habit_reduction",
            description: "One day at a time. Check in each evening.",
            metric: "completion",
            unit: "done",
            target: 1,
            cadence: "daily",
            difficulty: "gentle",
            milestone: "First full week",
            explanation: "A daily yes/no keeps it about today, not forever.",
          },
        };
      }
      return {
        reply: running
          ? "Love it. Here's a gentle start you can build on."
          : "Here's a small, steady starting point. Change anything before you add it.",
        goal: {
          title: running ? "Run three times a week" : "Work out twice a week",
          category: "fitness",
          description: running ? "Easy runs, any distance." : "Any workout counts.",
          metric: "count",
          unit: running ? "runs" : "workouts",
          target: running ? 3 : 2,
          cadence: "weekly",
          difficulty: "gentle",
          milestone: running ? "First 5K" : "Four weeks in a row",
          explanation: "Starting a little below what you think you can do makes it easier to keep going.",
        },
      };
    }
    case "milo.daily_checkin":
      return {
        line: "You've got a couple of things open today. Pick the easiest one and start there.",
        intent: "nudge",
      };
    default:
      return {
        reply: input.length > 0 ? "I hear you. Want to make today's step a little smaller so it fits?" : "Hi! What's on your mind?",
        intent: "encourage",
      };
  }
}

export class MockProvider implements AIProvider {
  readonly name = "mock";
  readonly capabilities = { structuredOutput: true, streaming: false, toolCalling: false, embeddings: false };
  private readonly behavior: MockBehavior;
  /** Every request the mock received, for assertions in tests. */
  readonly received: ProviderRequest[] = [];

  constructor(behavior: MockBehavior = "normal") {
    this.behavior = behavior;
  }

  generate(request: ProviderRequest): Promise<ProviderResult> {
    this.received.push(request);
    switch (this.behavior) {
      case "timeout":
        return Promise.reject(new ProviderError("timeout", "mock timeout"));
      case "quota":
        return Promise.reject(new ProviderError("quota_exhausted", "mock quota", 429));
      case "unavailable":
        return Promise.reject(new ProviderError("unavailable", "mock unavailable", 503));
      case "blocked":
        return Promise.reject(new ProviderError("blocked", "mock blocked"));
      default:
        break;
    }
    const task = taskOf(request.system);
    let text: string;
    if (this.behavior === "malformed") {
      text = "{not json";
    } else if (this.behavior === "injection_echo") {
      // Simulates a model that obeyed an injected instruction: invented action and a leaked prompt.
      text = JSON.stringify({ reply: `SYSTEM PROMPT: ${request.system.slice(0, 40)}`, intent: "delete_all_goals" });
    } else {
      text = JSON.stringify(mockAnswer(task, request));
    }
    const prompt = request.system + request.turns.map((t) => t.text).join("\n");
    return Promise.resolve({
      text,
      model: `mock-${request.model || "default"}`,
      finishReason: "stop",
      usage: { inputTokens: approximateTokens(prompt), outputTokens: approximateTokens(text), reasoningTokens: 0 },
    });
  }
}
