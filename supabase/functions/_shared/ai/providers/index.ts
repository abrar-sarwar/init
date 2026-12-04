// The provider registry. To add a provider: implement `AIProvider` in a new file and add a case here.
// Any service with an OpenAI-compatible API needs no new file: add a preset in config.ts.
import type { AIConfig } from "../config.ts";
import type { AIProvider, FetchLike } from "../types.ts";
import { GeminiProvider } from "./gemini.ts";
import { type MockBehavior, MockProvider } from "./mock.ts";
import { OpenAICompatibleProvider } from "./openai-compatible.ts";

export function makeProvider(config: AIConfig, env: (name: string) => string | undefined, fetcher: FetchLike): AIProvider {
  switch (config.provider) {
    case "gemini":
      return new GeminiProvider(env("GEMINI_API_KEY") ?? "", fetcher);
    case "mock":
      return new MockProvider(config.mockBehavior as MockBehavior);
    case "cloudflare":
    case "groq":
    case "openrouter":
    case "ollama":
    case "openai_compatible": {
      const openai = config.openai;
      if (!openai?.baseUrl) throw new Error(`AI provider "${config.provider}" has no base URL (CLOUDFLARE_ACCOUNT_ID or AI_OPENAI_BASE_URL)`);
      const apiKey = openai.apiKeyEnv ? (env(openai.apiKeyEnv) ?? "") : "";
      if (openai.apiKeyEnv && !apiKey) throw new Error(`${openai.apiKeyEnv} is not set`);
      return new OpenAICompatibleProvider({ name: config.provider, baseUrl: openai.baseUrl, apiKey, api: openai.api, structured: openai.structured, sendReasoningEffort: openai.sendReasoningEffort }, fetcher);
    }
    default:
      throw new Error(`unknown AI_PROVIDER "${config.provider}"`);
  }
}
