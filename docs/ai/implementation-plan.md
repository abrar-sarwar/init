# InIt AI: discovery and implementation plan (Phase 0)

## Repository audit (2026-12-03, `main` at 30027c9)

- iOS: Swift 6, SwiftUI, iOS 18+, `InItKit` package (Core, Features, DesignSystem, Supabase, Persistence, Tracking,
  Fixtures, Composition). MVVM, DI through `AppDependencies` assembled only in `AppContainer`.
- Milo already had the right seams: `MiloModelProvider` (rule-based `RuleBasedMiloProvider`, deterministic and
  offline), `MiloGuidanceProviding` (advice), `MiloContext`, `GoalProposal` with approve-only creation,
  `GroupChallengeIdeas`, `MiloMoments` (Today's line), `MiloInteractionEngine`. The Milo screen already says when
  replies are built in. Reused rather than duplicated.
- Goals: `Goal`, `GoalTarget`, `GoalCadence`, `ProgressionEngine`, `CommitmentCalendar` (periods, schedules),
  `TrackingRegistry.suitableSources` (the tracking registry the spec asks to respect), `GoalEditorViewModel(proposal:)`.
- Backend: Supabase, migrations 0001-0030 with RLS on every table and a schema contract test; `delete_my_account()`
  (0025). No Edge Functions existed. Hosted project is used by the owner's alpha; no migration is applied there.
- Local vs synced: goals, entries, focus, Health readings, nutrition live on the device (`LocalStore`); profiles,
  friends, circles, challenges, achievements, rewards sync when the flags are on.
- Existing hardcoded personalization: `RuleBasedMiloProvider` intents, `FixtureMiloGuidance` advice, `MiloMoments`
  lines, `GoalSuggestionCatalog`, `GroupChallengeIdeas`, `GoalMatchingEngine` (deterministic matching, ADR 0030).
- Many parallel worktrees/branches exist (stabilize/core, onboarding-v4, rc1, agent branches). This work is isolated in
  `~/dev/init-ai` on `feature/init-ai-foundation`, cut from `main`. No other worktree touched.

## Baseline (before any change)

`make package-test` on `main` 30027c9 in the new worktree: 1,299 tests; 7 failed (10 issues), all pre-existing:
- Supabase schema contract ×3 (RLS/policy/grant coverage over the full migration chain);
- Circle pods / Today ×3 (`PodFeatureTests` 282, 346-347, 377-381);
- Time-lapse frame cost (timing, machine at load ~60).
These are recorded separately from anything this branch introduces (see `evaluation-results.md`).

## Plan executed

Phase 1 infrastructure → Phase 2 Milo intelligence → Phase 3 intelligent goals, as built in `architecture.md`.
Phase 4 (social) is prepared, not implemented: matching stays deterministic; see `development-roadmap.md`.
Numbering: migration 0031, ADR 0033 (0031/0032 are used by `stabilize/core`).
