# ADR 0005: xcconfig → Info.plist configuration with credential guards

**Status:** Accepted · 2026-11-29

## Context
The app needs environment-specific, non-secret configuration without embedding privileged keys and
without a secrets manager dependency.

## Decision
`Shared/Development/Production.xcconfig` define `INIT_ENVIRONMENT`, `SUPABASE_URL` and
`SUPABASE_ANON_KEY`; gitignored `Secrets.*.xcconfig` files override them locally. `project.yml`
surfaces them into Info.plist; `ConfigurationLoader` validates them. Privileged key shapes are
rejected at load time. Production requires a backend; debug builds may fall back to fixtures.

## Consequences
- Zero runtime dependencies for configuration; fully unit-tested.
- CI must inject the anon key through the same xcconfig mechanism.
- Rotating the anon key is a config change, not a code change.
