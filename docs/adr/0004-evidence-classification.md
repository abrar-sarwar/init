# ADR 0004: Evidence classification is metadata, never a weight

**Status:** Accepted · 2026-11-29

## Context
The product distinguishes device-corroborated, inferred, self-reported and unconfirmed activity,
but must never treat missing evidence as dishonesty.

## Decision
`EvidenceClassification.progressWeight` is `1` for every case and the engine multiplies by it,
making the invariant explicit and testable. Classification is displayed (`EvidenceBadge`) with
neutral tones and recorded in `ProgressSnapshot.evidenceBreakdown` for transparency.

## Consequences
- Leaderboards in later phases may *filter* by evidence class if a circle opts in, but may never
  discount a person's own progress.
- Any future change to weighting requires revisiting this ADR and the product rule.
