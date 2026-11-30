# ADR 0007: Avoid Xcode-only macros where it keeps the package verifiable with plain SwiftPM

**Status:** Accepted · 2026-11-29

## Context
Phase 00 was built on a machine with only the Command Line Tools. Several Apple macros
(`#Preview`, `@Entry`, SwiftData `@Model`/`@ModelActor`, and `@State` in the macOS 27 SDK) have
plugins that ship only inside Xcode. We still want `swift test` to verify the whole stack.

## Decision
- Use explicit `EnvironmentKey` types instead of `@Entry`.
- Wrap `#Preview` blocks in `#if os(iOS)`.
- Compile the SwiftData cache under `#if os(iOS) && canImport(SwiftData)`; keep an in-memory
  `GoalCache` for every platform.
- `scripts/package-test.sh` selects a macOS 26.x SDK and the Swift Testing plugin path when Xcode
  is absent. SwiftFormat's `environmentEntry` rewrite is disabled.

## Consequences
- Slightly more verbose environment code.
- The iOS-only SwiftData file is not compiled on this machine and must be verified in Xcode.
- Revisit once CI runs on Xcode: the guards can stay (harmless) or be relaxed.
