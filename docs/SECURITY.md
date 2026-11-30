# Security and privacy requirements

## Credentials

- **Never commit credentials.** `Config/Secrets*.xcconfig`, `.env*` and common key files are
  gitignored. `Config/Secrets.example.xcconfig` is the only template and contains placeholders.
- **Only the Supabase anon/publishable key may ship in the app.** It is a project identifier, not
  a secret; authorization is enforced by row-level security. The service-role key must never exist
  in this repository, in CI variables exposed to the app build, or in the app.
- `ConfigurationLoader` refuses to start if the configured key has privileged shape
  (`sb_secret_` prefix or a legacy JWT whose `role` is not `anon`). SwiftLint has a custom rule
  that fails on `sb_secret_` / `service_role` string literals.
- Server-side secrets (AI provider keys, sponsor integrations, APNs keys) live only in Supabase
  Edge Function secrets or equivalent server configuration.

## Authorization

- All private user data is protected server-side: PostgreSQL row-level security on every table,
  with policies written per role. The client never decides what it may read.
- Edge Functions perform any privileged operation and validate the caller's JWT.
- The app treats `RepositoryError.unauthorized` as a normal, expected state.

## Data defaults

- Goals default to `private`. Sensitive categories (finance, habit reduction, wellness) are
  always private by default; the user may choose to share.
- Circles default to `private`.
- Profiles expose only handle, display name, bio and media the user uploaded.

## Health, motion and location

- Access is optional, requested per purpose, and only when a goal's `TrackingPreference` asks for it.
- Raw location histories are never stored server-side in shareable form and never shown to
  circles or sponsors. Only derived facts (e.g. "a visit matched your gym goal") are kept.
- HealthKit data is never used for advertising, sponsor targeting or sold in any form.
- Missing tracking evidence is displayed neutrally (`EvidenceClassification`) and never framed as
  dishonesty; every classification counts in full toward progress.

## AI (Milo)

- `MiloGuidanceProviding` returns suggestions only. No implementation may create, modify or
  archive goals, record progress, change visibility, or call privileged APIs.
- Prompts and model calls happen server-side (Edge Functions) with per-user authorization;
  provider keys never reach the device.
- Milo output is labelled as suggestions in the UI.

## Public content (future)

Reporting, blocking and moderation tooling ship before any public surface (public circles' content,
video) is enabled. Sponsored content is always disclosed.

## Operational

- No cloud infrastructure is deployed, purchased or published without explicit approval.
- Logging uses `os.Logger`; personal data is marked `.private`.
- Dependencies are limited to Apple frameworks and `supabase-swift`.
