# ADR 0040: Milo conversations stay on the device; InIt AI alpha access is decided by the server

Status: accepted on `integration/ai-beta` (2026-12-04). Extends ADR 0033 and 0038. Not merged, not deployed.

## Context

Milo's conversation disappeared at every relaunch. Friends are about to test InIt, and only a few trusted testers
should reach the AI provider, within Cloudflare's free daily allowance, with consent, and with a way to stop
everything at once.

## Decision

**Conversations** are kept on the device only (`LocalMiloConversationStore`): one file per account id, complete file
protection, excluded from backups, at most 30 conversations / 90 days, wiped with the account. People can start a new
conversation, open, delete one, delete all, and turn saving off. Saved conversations are kept apart from:
temporary AI context (only the open conversation's last turns from the past 6 hours go with a request, and only with
consent), approved memories (never created from history), InIt's verified data, and inferred patterns. A restored
action card is a read-only note; it can't be confirmed again with stale numbers. No cloud sync.

**Alpha access** (migration 0044) is enforced in `ai_reserve`, which only the gateway can call and which runs before
any provider call: `init_ai.testers` (allowlist, per-person switch and lower limit) and `init_ai.access_policy`
(`require_allowlist`, default on; `paused`, an emergency stop without a redeploy). Neither table is reachable through
the API. `ai_access()` lets the app say "open to invited alpha testers only"; the app's view is never the control.

**Milo's development tools** (synthetic sample history) need `AI_DEV_TOOLS = YES` in a development build. Friends'
builds are development-environment builds too, so `isDevelopment` alone was not enough.

## Consequences

- Switching accounts on one phone never shows another account's conversations; signing out keeps them for that
  account only.
- Reopening an old conversation doesn't resend it to the provider.
- A modified client can't use AI without being on the list; turning the list off later is one SQL update.
- The gateway reports `not_enrolled` (403); the app answers with built-in Milo.
