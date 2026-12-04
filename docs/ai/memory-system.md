# Milo's memory

Foundation only: structured rows, no embeddings or vector search (not justified at this size).

## Layers

| Layer | Where | Lifetime | Used by the model |
|---|---|---|---|
| 1. Short-term conversation | the Milo screen's messages, on the device | until "Clear conversation" or app restart | last 6 turns (chat), 2 (goal drafts) |
| 2. Saved preferences (`preference`) | `ai_memories` | until deleted or `expires_at` | yes, if approved and memory consent is on |
| 3. Derived patterns (`pattern`) | `ai_memories`, `source = derived_on_device` | same | same. Nothing produces these yet |
| 4. Current goal context (`goal_context`) | goals themselves, via `AIContextBuilder` | live | through CONTEXT, not memory |
| 5. Long-term approved (`long_term`) | `ai_memories` | same | same |

Every row: `id`, `user_id` (owner), `kind`, `content` (≤160), `source`, `confidence`, `consent_status`
(`proposed`/`approved`), `created_at`, `updated_at`, `expires_at`.

## Rules

- Nothing is saved silently. A memory is proposed only when the person explicitly asks ("Remember that I prefer
  evening workouts"), shown as a card, and saved as `approved` only when they tap **Remember**.
- `MiloMemoryPolicy.isSensitive` refuses health, medication, mental health, substances, sexuality, religion, politics,
  money trouble, named relationships, phone numbers and emails. No model ever proposes or writes memories.
- Memory needs its own consent ("Let Milo use saved memories"), on top of external-processing consent.
- People can see and delete each memory and delete all in Milo's AI settings. Editing in place is not built yet
  (delete and re-tell is the workaround).
- RLS: owner-only for every operation; a trigger forbids changing a memory's owner. The gateway reads memories with
  the caller's JWT, so it can't read anyone else's.
- Account deletion: `ai_memories.user_id` cascades from `auth.users`; covered by `supabase/tests/ai_foundation.sql`.

## Not built (roadmap)

`memory.extract` (proposing memories from conversation, always for approval), on-device derived patterns
("more consistent on weekends") written as `pattern` proposals, editing, expiry defaults per kind.
