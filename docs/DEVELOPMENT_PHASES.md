# Development phases

Each phase ends with a buildable, tested app. Later phases must not be started early.

| Phase | Theme | Key outcomes |
|---|---|---|
| **00** | **Project foundation** *(this phase)* | XcodeGen project, modular package, DI, configs, secure config loading, design tokens, five-tab shell, placeholders, test infra, lint, docs |
| 01 | Goals & check-ins | Supabase schema + RLS for profiles/goals/entries, auth (Sign in with Apple, email), goal creation flow, manual check-ins, remote repositories, SwiftData cache, Today screen live |
| 02 | Circles | Create/join private, public and request-only circles, membership, collective progress, Realtime updates |
| 03 | Social surface | Group messaging, announcements, message of the day, profile editing, media upload (Storage), themes |
| 04 | Automatic tracking | HealthKit, Core Motion, Core Location visits; purpose-specific permission flows; evidence classification wired end-to-end; widgets & App Intents |
| 05 | Leaderboards & challenges (unsponsored) | Opt-in configurable leaderboards, challenge primitives, Swift Charts insights |
| 06 | Milo intelligence | Edge Function–mediated AI guidance, pgvector matchmaking, on-device Core ML signals; strict advisory contract |
| 07 | Milo expression | Rive mascot, moods, free customisation, achievement unlocks |
| 08 | Video discovery | AVFoundation capture/playback, vertical feed, moderation tooling, reporting & blocking |
| 09 | Sponsored challenges | Sponsor tooling, disclosure UI, revenue instrumentation; no paywalls |

## Phase 00 status

Done and verified on this machine (SwiftPM, macOS SDK, Swift 6.4 toolchain):

- `InItKit` builds; 47 Swift Testing tests pass across 9 suites.
- `xcodegen generate` produces `InIt.xcodeproj` with `InIt-Development` and `InIt-Production` schemes.
- `swiftformat --lint` passes.

Not verifiable on this machine (no Xcode installed): iOS simulator build and launch, app-target
XCTest/XCUITest runs, SwiftLint, SwiftData implementation compile. See README "Known limitations"
in the Phase 00 report and `docs/DEVELOPMENT_SETUP.md`.
