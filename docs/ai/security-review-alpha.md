# InIt AI: security and privacy review for the friends-only alpha

Branch `integration/ai-beta`, 2026-12-04. Scope: everything AI on this branch (gateway, migrations 0031/0040/0044,
Milo actions, conversation history, settings), plus how it meets the beta's sign-in, sync, feedback and diagnostics.
Method: code reading, the gateway's 243 tests, the SQL tests (all 30 files on a stack migrated in the hosted order),
live checks on the local Edge runtime, and the Swift tests named below.

| Area | Finding | Status |
|---|---|---|
| Cross-account leakage | Gateway identity comes only from Supabase Auth (`/auth/v1/user`); a user id in the body is ignored (test). Every AI table is owner-only under RLS (`ai_foundation.sql`). On the device, conversations are one file per account id; the whole tab view is rebuilt per account, so in-memory messages can't carry over (`MiloConversationHistoryTests.isolatedPerAccount`). | OK |
| Memory access | Memories are read by the gateway as the person (RLS); only approved, unexpired ones, and only with memory consent. History is never promoted to memory (test). | OK |
| Conversation history exposure | Device only; complete file protection on device; excluded from backups; never synced; never sent as a whole (only the open conversation's last turns from the past 6 hours, with consent; test). Wiped with the account. Kept for that account on sign-out. | OK. Note: Beta feedback lets a person attach a screenshot they pick from their photos; one of the Milo screen would share what is on it. The screen says "Screenshot attached" but doesn't preview it. |
| Concurrency of saves | Found and fixed: two quick saves (or a save and a delete) could interleave in the file store and lose a conversation or bring a deleted one back. Saves are now chained and deletes wait for them (`savesAreSerialized`). | Fixed |
| Prompt injection | Person-written text is fenced as untrusted; the safety screen answers crisis/medical/diet messages without the provider; output is schema-checked, numbers and claims grounded, actions limited to what the person can use and built by InIt. A restored card is a note, never a button. | OK (scenario suite: 54 scripted + live subsets) |
| Invalid action execution | Every state change needs a tap, re-reads the goal, refuses if it changed, can't run twice, and since this branch refuses any target change beyond the number (`countsOncePerDay`, metric, cadence, bound kept; `targetSince` set like the editor). | OK (tests) |
| Budget manipulation | Reservation and settlement only through `ai_reserve`/`ai_settle`, which require the gateway key header (hash stored) and use `auth.uid()`; usage tables not writable by clients (SQL tests). Per-person request, burst and cost caps; global 9,000-neuron brake. | OK |
| Concurrent abuse | 10 simultaneous requests with a limit of 3 served exactly 3 (earlier E2E); lock order fixed in 0040. | OK |
| Alpha access | Allowlist and pause enforced in `ai_reserve` before counters or the provider; tables unreachable through the API; self-enrolment refused (`ai_alpha_access.sql`, live 403/503 checks). | OK |
| Credentials | Cloudflare token only in the gitignored `supabase/functions/.env` and (when approved) Supabase secrets; the app gets the anon key only. Scan of all 89 changed files: no secrets; no secret files tracked. Hosted script never prints the token or gateway key. | OK |
| Account deletion | AI tables, testers and usage cascade from `auth.users` (SQL tests); device conversations and preferences are in the account wipers. | OK |
| Consent revocation | Checked on every gateway request; turning it off stops all provider calls immediately. Saved conversations stay on the device until deleted (they were never sent as a whole). | OK |
| Sensitive logging | Gateway logs carry event names, task ids, error kinds, token counts and timings only (test: no message text or user id). No `Logger`/diagnostics calls in Milo or AI code on the device. Beta diagnostics carry types and cases only. | OK. Minor: `LocalStore`'s "unreadable file" error log names the key, which contains the account UUID. |
| HealthKit | Health-derived goals are excluded before any request (`AIContextBuilder.eligibleGoals`); patterns ignore health-derived entries; `health_context` can't be turned on (SQL check constraint). A person can still type health details into a message themselves; medical questions get a fixed safety answer without the provider. | OK |
| Development tools | Sample history needs `AI_DEV_TOOLS = YES` in a development build; friends' builds (Release-Development, same bundle id) don't have it (test). | Fixed in this branch |
| Real-user processing | Hosted AI is not deployed; `AI_ENABLED=false` is the default in the hosted script; the allowlist is on with nobody listed. | Off until approved |

Open items before real friends use it: provider terms for this use, the privacy notice (naming Cloudflare as the AI
provider and listing what is sent), age requirements, and the owner's approval of each hosted step
(docs/ai/hosted-alpha.md).
