# ADR 0003: Keep the progression engine dependency-free

**Status:** Accepted · 2026-11-29

## Context
Progress computation is the product's core and must be shared by the app, widgets, App Intents,
tests and potentially server-side validation.

## Decision
`ProgressionEngine` and all domain models in `InItCore` import Foundation only. Time is injected
(`asOf:`), the calendar is a property, and all inputs are value types.

## Consequences
- Deterministic unit tests at fixed instants (see `ProgressionEngineTests`).
- Device tracking, AI and storage are adapters that produce `ProgressEntry` values; they never
  compute progress themselves.
