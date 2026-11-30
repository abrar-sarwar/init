# ADR 0009: Native Google sign-in via the official SDK, exchanged with Supabase Auth

**Status:** Accepted · 2026-11-29

## Context
The founder wants two sign-in options for now: Continue with Google and Continue with Email. Sign in
with Apple waits for an Apple Developer membership. Accounts must not duplicate across methods.

## Decision
- Add `GoogleSignIn-iOS` (official SDK) as the second third-party dependency, isolated in the
  `InItGoogleAuth` module behind `FederatedSignInProviding` (declared in `InItCore`).
- The provider returns a Google **ID token** bound to a nonce. `AuthRepository.signIn(with:)` exchanges
  it with Supabase (`signInWithIdToken`), which verifies signature, audience and nonce, creates the
  user on first use, and links identities sharing a verified email. Sessions are persisted and
  refreshed by supabase-swift (Keychain).
- Only public OAuth client ids are configured (`GIDClientID`, `GIDServerClientID`, reversed id URL
  scheme). An iOS OAuth client has no secret; the Web client secret lives only in the Supabase dashboard.
- The welcome button follows Google's branding (unmodified "G", approved wording, neutral surface).
- Without a backend, the local development store accepts the SDK result and links by email. This is
  development-only and labelled as such; it performs no token verification.
- A labelled test double (`FakeFederatedSignInProvider`, DEBUG launch argument) drives UI tests.

## Consequences
- Apple later = one new `FederatedSignInProviding` implementation plus an entitlement; no rewrite.
- App Store rule: apps offering third-party sign-in must also offer Sign in with Apple (or an
  equivalent privacy-preserving option) before public release. Tracked as a release gate.
- The real Google sheet cannot be exercised in automated tests; it needs manual verification with
  real client ids.
