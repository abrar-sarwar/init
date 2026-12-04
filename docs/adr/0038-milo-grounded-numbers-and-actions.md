# ADR 0038: Milo's numbers come from InIt; actions are typed, built by InIt and confirmed

Status: accepted on `feature/init-ai-foundation` (2026-12-04). Extends ADR 0033. Not merged, not deployed.

## Context

Live runs of gpt-oss-20b (docs/ai/cloudflare-workers-ai.md) showed the model drifting on numbers: it called a target
of 10 "12" and suggested 15 when InIt had computed 12. Both models also described a suggested change as already made.
Prompt wording reduced the claims but cannot guarantee anything. Milo is also asked to help with goals, focus,
reminders and shared goals in conversation, without the person hunting through screens.

## Decision

1. **InIt owns every number, and the sentence around it.** The gateway turns the minimised context into named facts
   (`{g1.target}`, `{g1.suggested}`, `{g1.done}`, `{g1.left}`, `{g1.percent}`, `{g1.streak}`, `{g1.recent}`,
   `{today.done}` …, `grounding.ts`). A placeholder stands for a **whole sentence InIt writes** from the goal's title,
   value, unit and cadence (`buildStatements`: "Your Gym target is 5 workouts a week."). The model may only place
   placeholders between its own sentences; a placeholder inside one of its sentences, an unknown one, a digit or number
   word it wrote, or a claim that something was set, changed, scheduled or completed (when it wasn't) removes that
   sentence. A reply with nothing left is rejected and the app answers with built-in Milo. The device repeats the number
   and claim check (`MiloReplyGrounding`) as a second line.

   The first version substituted bare values inside the model's sentences ("You've done {g1.done} of …"). The numbers
   were right but the grammar around them was the model's, which produced "10 pages pages" and "3 workouts gym
   sessions". Patching word combinations one by one was rejected; with whole-sentence rendering the model never writes
   the words next to a number.
2. **Actions are typed and carry no numbers.** The model may add one `action` (`kind`, goal reference, qualifier such
   as `easier`/`evening`/`short`). The gateway drops kinds this person can't use (`can` from the capability registry),
   unknown goal references and unknown qualifiers. The app builds the concrete action with InIt's own rules
   (`MiloActionPlanner`: AdaptiveAccountability's computed target, otherwise about 60% rounded, 5 → 3; reminder times
   from the qualifier or the person's preference; focus lengths) and shows it as a native card. State-changing actions
   run only after a tap, through the normal repositories, and refuse if the goal changed since the card was made.
3. **One capability registry** (`MiloCapabilityRegistry`) says what this person can actually use, from
   `AppDependencies` (reminders only where a scheduler exists, shared goals only for circle members, …). It feeds the
   prompt, the gateway's action filter and Milo's on-device "what can you help with?" answer.
4. **No inference where InIt already knows the answer.** "What did I accomplish this week?" and "what can you help
   with?" are answered on the device from InIt's data (`MiloActionIntent`, `MiloWeekSummarizer`). The same intent
   router gives built-in Milo (AI off or unavailable) the same verified actions.
5. **Personalization is split** into explicit preferences (set by the person, on the device, editable, removed with
   the account) and inferred patterns (fixed thresholds over the person's own manual check-ins, phrased "seems",
   dismissable, never inferred again once dismissed, never from Health data). Only pattern kinds are sent, never text.
6. **Routing:** a task can be mapped to another model of the same provider (`AI_TASK_MODELS`), priced per model and
   sent to one model only. Off by default: the live comparison showed no benefit for 120B on these tasks.

## Consequences

- A model that ignores the rules loses sentences or whole replies (live, prompt v4: 10 of 44 replies needed a repair,
  3 were rejected; every repair seen was a number written in words); the fallback is built-in Milo, never an
  unverified number or a mangled phrase.
- InIt's sentences are plainer than free prose. That is the trade for exact numbers and correct grammar.
- Correct figures written as words ("six days") are rejected too. Accepting digits that merely match one of InIt's
  values was considered and rejected: the observed failure ("target of 12" when 12 was the *suggested* value) would
  pass such a check.
- `AIActionKind`/`AIActionGate` (ADR 0033) stay for goal drafts and memory proposals; conversational actions use
  `MiloActionKind`.
