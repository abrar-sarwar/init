# ADR 0002: All real code lives in a local SwiftPM package with strict module boundaries

**Status:** Accepted · 2026-11-29

## Context
We need clear separation between presentation, domain, persistence, networking, intelligence and
platform services, testability without the simulator, and reuse by future widgets/intents.

## Decision
`Packages/InItKit` contains `InItCore`, `InItConfiguration`, `InItDesignSystem`, `InItFeatures`,
`InItFixtures`, `InItPersistence`, `InItSupabase` and `InItComposition`. The iOS target holds only
`@main`, assets and app-host tests. The package declares macOS as well as iOS so it type-checks and
tests with `swift test`.

## Consequences
- Import rules (docs/ARCHITECTURE.md) are enforced by the module graph, not by convention.
- A handful of iOS-only APIs need `#if os(iOS)` guards.
- Single package rather than one package per feature: fewer manifests, no premature abstraction.
