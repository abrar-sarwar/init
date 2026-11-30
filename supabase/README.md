# Supabase

Reserved for Phase 01: SQL migrations (profiles, goals, progress_entries, circles, memberships),
row-level security policies, and Edge Functions. Nothing is deployed in Phase 00.

Rules (see docs/SECURITY.md): every table gets RLS; policies are per role; the service-role key is
used only by server-side tooling and never by the app or this repository's committed files.
Local secrets belong in `supabase/.env` (gitignored).
