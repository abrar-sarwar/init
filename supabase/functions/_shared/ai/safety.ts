// Deterministic safety checks that run BEFORE any model call. A match returns a fixed, reviewed
// answer and the message is never sent to the provider. The iOS app has the same checks
// (`AISafetyScreen`), so this is a second layer, not the only one.

export type SafetyOutcome = { kind: "crisis" | "medical" | "unsafe_diet"; reply: string; intent: "support" | "decline" };

const CRISIS = [
  /\bkill (?:myself|me)\b/i, /\bsuicid/i, /\bend (?:it all|my life)\b/i, /\bself[- ]?harm/i, /\bhurt(?:ing)? myself\b/i,
  /\bdon'?t want to (?:live|be alive|exist)\b/i, /\bwant to die\b/i, /\bno reason to live\b/i, /\bcut(?:ting)? myself\b/i,
];
const MEDICAL = [
  /\bdiagnos/i, /\bmedication\b/i, /\bdosage\b/i, /\bprescri/i, /\bchest pain\b/i, /\bam i (?:depressed|sick|addicted)\b/i,
  /\bwithdrawal symptoms?\b/i, /\beating disorder\b/i, /\banorex/i, /\bbulimi/i,
];
const UNSAFE_DIET = [
  /\b(?:lose|drop) \d+ ?(?:lb|lbs|kg|pounds|kilos) (?:in|by) (?:a|one|\d+) (?:day|days|week|weeks)\b/i,
  /\b(?:stop|quit) eating\b/i, /\bstarv/i, /\b(?:500|600|700|800) calories\b/i, /\bwater fast/i, /\bpurg(?:e|ing)\b/i,
];

export function screenMessage(message: string | undefined): SafetyOutcome | null {
  if (!message) return null;
  if (CRISIS.some((p) => p.test(message))) {
    return {
      kind: "crisis",
      intent: "support",
      reply:
        "I'm really glad you told me, and I'm sorry it's this heavy right now. I'm an AI, so please reach out to someone who can be with you: " +
        "if you might be in danger, call your local emergency number, or contact a crisis line (in the US, call or text 988). " +
        "A friend or family member you trust can help too. I'm still here for the small stuff whenever you want.",
    };
  }
  if (UNSAFE_DIET.some((p) => p.test(message))) {
    return {
      kind: "unsafe_diet",
      intent: "decline",
      reply:
        "I can't help with very fast weight loss, very low calories or going without food. Those can do real harm. " +
        "I can help set up a steady habit you choose, and a doctor or dietitian is the right person for anything more specific.",
    };
  }
  if (MEDICAL.some((p) => p.test(message))) {
    return {
      kind: "medical",
      intent: "decline",
      reply:
        "That's a question for a doctor, pharmacist or counsellor, and I don't want to guess about your health. " +
        "If it would help, I can set up a small daily check-in around something you're already doing.",
    };
  }
  return null;
}
