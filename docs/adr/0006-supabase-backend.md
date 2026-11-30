# ADR 0006: Supabase backend, anon key only, RLS as the authorization boundary

**Status:** Accepted · 2026-11-29

## Context
The stack mandates Supabase Auth, PostgreSQL, Realtime, Storage and Edge Functions.

## Decision
`supabase-swift` is the only third-party dependency. `InItSupabase` owns the client factory and
Supabase-backed repositories; everything else talks to `InItCore` protocols. The client holds only
the anon/publishable key. Privileged work (AI calls, sponsor operations) runs in Edge Functions.

## Consequences
- Phase 01 adds schema + RLS migrations under `supabase/` and remote repository implementations.
- No infrastructure is provisioned in Phase 00; nothing is deployed without approval.
