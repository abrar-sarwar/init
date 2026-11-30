# Development phases

Each phase ends with a buildable, tested app. Later phases must not be started early.

The authoritative, full roadmap (Phases 00–15) is the founder's master specification,
`docs/MASTER_SPEC.md` §37, executed task by task from `.council/roadmap.json` by the autonomous
council (see `docs/AUTONOMY_POLICY.md`). The table below is the short form.

| Phase | Theme | Key outcomes |
|---|---|---|
| **00** | **Project foundation** *(this phase)* | XcodeGen project, modular package, DI, configs, secure config loading, design tokens, five-tab shell, placeholders, test infra, lint, docs |
| 01 | Auth, goals & check-ins | Supabase schema + RLS for profiles/goals/entries, auth (Sign in with Apple, email), goal creation flow, manual check-ins, remote repositories, SwiftData cache, Today screen live |
| 02 | Automatic tracking | Tracking providers, HealthKit, location attendance, motion, timers, evidence engine, dedup |
| 03 | Social infrastructure | Friends, circles with roles/invites/requests, visibility, reporting, blocking, messaging |
| 04 | Discovery & matchmaking | Search, deterministic recommendation engine, eligibility filters, starter communities, evaluation |
| 05 | Milo foundation | Mascot architecture, provider-independent intelligence, typed tools, OpenAI adapter (server-side), safety tests |
| 06 | Adaptive intelligence | Structured memory, routine analysis, reflections, adjustment proposals, provider routing, evals |
| 07 | Community progression | Collective/parallel/competitive goals, challenges, leaderboards, recaps, support mechanics |
| 08 | Personalization | Profile/circle media and themes, Milo customization, achievement cosmetics, accessibility |
| 09 | Reels & actionable content | Video architecture, feed, journey adoption, moderation |
| 10 | Sponsored challenges | Sponsor models, internal admin, optional participation, privacy-separated analytics |
| 11 | Native integrations | Widgets, Live Activities, App Intents, notifications, deep links |
| 12 | Production readiness | Security/authorization/privacy/AI-safety audits, performance, account deletion |
| 13 | Private beta | TestFlight prep, demo accounts, feedback, crash reporting (founder approval to distribute) |
| 14 | Investor & sponsor readiness | Demo environment, architecture and business documentation, labelled projections |
| 15 | Public release preparation | Final brand/icon/mascot approval, store assets, guidelines, launch review (founder approval) |

## Phase 00 status

Done and verified on this machine (SwiftPM, macOS SDK, Swift 6.4 toolchain):

- `InItKit` builds; 47 Swift Testing tests pass across 9 suites.
- `xcodegen generate` produces `InIt.xcodeproj` with `InIt-Development` and `InIt-Production` schemes.
- `swiftformat --lint` passes.

Verified later the same day with Xcode 27.2 on an iPhone 17 (iOS 27.2) simulator: `xcodebuild build`
succeeded, 3 app unit tests and 2 UI tests (all five tabs reachable, Today shows fixture goals)
passed, and the app launched (screenshot kept by the council). SwiftLint remains uninstalled.
