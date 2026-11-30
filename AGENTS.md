# InIt — instructions for AI coding agents

This file is read by AI coding agents. `CLAUDE.md` carries the same content for Claude Code. Keep both in sync.

## What this is
Native iOS (Swift 6, SwiftUI, iOS 18+) consumer social app for pursuing goals with friends. Tagline
"We're in it together." Not fitness-only. Backend is Supabase. Read `docs/` before non-trivial work:
`ARCHITECTURE.md`, `PRODUCT_REQUIREMENTS.md`, `DEVELOPMENT_PHASES.md`, `SECURITY.md`, `adr/`.

## Repository map
- `project.yml` — XcodeGen spec (source of truth). `InIt.xcodeproj` is generated and gitignored.
- `App/InIt` — thin app target (`@main` only). `App/InItTests`, `App/InItUITests` — XCTest/XCUITest.
- `Packages/InItKit` — all real code. Modules: `InItCore` (domain, pure Foundation),
  `InItConfiguration`, `InItDesignSystem`, `InItFeatures` (MVVM screens), `InItFixtures`,
  `InItPersistence`, `InItSupabase`, `InItComposition` (DI root).
- `Config/*.xcconfig` — build configuration. `Config/Secrets*.xcconfig` are gitignored; only
  `Secrets.example.xcconfig` is committed.

## Commands
```bash
make generate        # regenerate Xcode project after editing project.yml
make package-test    # swift test for the package (works without Xcode)
make test            # app + UI tests on a simulator (needs Xcode)
make lint            # swiftformat --lint (+ swiftlint if installed)
make format
```
Always run `make package-test` and `make lint` before claiming work is done. If Xcode is available,
also run `make build` / `make test`. Never claim something works that was not run.

## Hard rules
1. **No credentials in the repo or app.** Only the Supabase anon/publishable key may be configured,
   via gitignored xcconfig. Never the service-role key. Never add secrets to `project.yml`, source,
   plists, docs or tests.
2. **`InItCore` imports Foundation only.** No SwiftUI, SwiftData, Supabase, HealthKit, AI SDKs.
3. **External services go behind protocols** in `InItCore` with in-memory implementations in
   `InItFixtures`. Concrete wiring happens only in `InItComposition.AppContainer`.
4. **Evidence never discounts progress.** `EvidenceClassification.progressWeight` stays `1`.
   Missing evidence is never framed as dishonesty.
5. **Milo is advisory.** `MiloGuidanceProviding` implementations may not mutate goals, progress,
   visibility or call privileged APIs.
6. **Privacy defaults.** Goals and circles default to private. Health/location are optional,
   purpose-specific; raw location history is never shared. Health data is never used for ads.
7. **Design tokens only.** Views use `@Environment(\.colors)`, `Typography`, `Spacing`, `Radius`,
   `Motion`. No literal colors/fonts/magic spacing in feature code. Respect `reduceMotion`.
8. **Phase discipline.** Implement only the current phase (see `docs/DEVELOPMENT_PHASES.md`).
   Placeholders for later work use `ComingSoonCard`, honestly labelled.
9. **No deploys, purchases or publishing** without explicit approval. No new third-party
   dependencies without an ADR.
10. **Swift 6 strict concurrency.** View models are `@MainActor @Observable`; domain types are
    `Sendable`; repositories are actors or `Sendable` structs.

## Conventions
- MVVM per screen: `XViewModel` (+ `LoadState`) and `XView` in `InItFeatures/<Feature>/`.
- Tests: Swift Testing (`@Suite`/`@Test`) in the package; XCTest only in app-host targets.
- Fixtures: `DevelopmentFixtures` with fixed UUIDs and a frozen `referenceDate`. Label clearly.
- Previews: `#if os(iOS)` + `#Preview`, using `AppDependencies.preview`.
- Macros that need Xcode plugins (`@Entry`, `@Model`) are avoided or iOS-guarded (ADR 0007).
- Logging via `os.Logger`, personal data marked `.private`. No `print`.
- Commit messages: imperative, scoped (`core:`, `features:`, `design:`, `config:`, `docs:`).

## When adding a feature
1. Model it in `InItCore` (value types + protocol) → 2. fixture/in-memory impl in `InItFixtures` →
3. view model + view in `InItFeatures` → 4. wire in `AppContainer` → 5. tests → 6. docs/ADR if a
decision was made.

## Autonomous development council
`.council/roadmap.json` is the machine-readable roadmap executed by the orchestrator in
`~/dev/council` (see its README). Agents acting as council seats must never edit `.council/`,
never commit (the orchestrator commits), and must end their final message with the
`COUNCIL_RESULT` block the orchestrator asks for. Product scope and process rules: `docs/MASTER_SPEC.md`,
`docs/AUTONOMY_POLICY.md`. Never edit `.council/`, secrets, CI or lint policy; never disable or delete tests.
