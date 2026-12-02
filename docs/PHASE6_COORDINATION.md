# Phase 6 coordination notes (coordinator, updated 2026-12-02 ~01:50 EST)

RC branch `release/accountability-rc1` in `~/dev/init-rc`, tip d7e1e9c when the workers started.
Only the coordinator (or the single onboarding-merge worker) writes to this worktree.

## Running workstreams (each in an isolated worktree branched from d7e1e9c; no simulator runs by workers)
W1 group commitment creation/invitations (0021), W2 automatic group contributions (0022), W3 circle achievements (0023),
W4 profile frames/banners (0024), W5 account deletion (0025), W7 iPhone readiness + SwiftLint + device docs.
W1 and W2 both create `GroupCommitmentTrackingLink.swift` with IDENTICAL text (clean add/add merge); W1 owns the local store,
`AppDependencies.groupTrackingLinks` and its wiring; W2's service takes the protocol as an init parameter: after both
merge, wire `GroupContributionSyncService` with `dependencies.groupTrackingLinks`.

## On hold: onboarding merge (W-onb)
init-96 (owner of feature/onboarding-redesign) asked to WAIT for its "stable" message before fixing a merge commit; more
commits are coming to OnboardingViewModel, UITestSupport and tour/leaf files. Do not merge before that message arrives.
When it arrives: merge that exact hash with the policy in docs/INTEGRATION_MATRIX.md (onboarding line wins for its own
files; keep our UITestSupport helpers; Health step requests only the chosen commitments' types, sleep optional and
explained; Milo's dialogue Chalkboard SE Bold via Typography.script*). A first merge attempt was aborted on purpose
(the RC is clean).

## Order of merging into the RC, after the workers report
1. W7 (docs/scripts/lint) 2. W5 (account deletion, 0025) 3. W4 (0024) 4. W3 (0023) 5. W1 (0021) 6. W2 (0022)
then wire the seam, then onboarding (when stable), then renumber nothing: migration numbers are already disjoint.
After each merge: make lint, make package-test, SQL chain, iOS compile.

## Verification plan once merged (serial, one simulator at a time, machine permitting)
SQL: fresh chain 0001-0025 and upgrade from an older DB; all supabase/tests; two-account scripts.
iOS: full UI suite on a quiet machine, then the end-to-end flow (account -> onboarding -> circle -> shared
commitment -> automatic contribution -> shared achievement -> reward -> equip -> second account sees it).
Do not claim the criterion unless that exact flow ran.


## Update 2026-12-02 ~03:10 EST
Merged into the RC (all verified with lint + package tests on the merged tree, 1,092 tests at ceefc33): W7 device docs/lint,
W2 automatic contributions (+ wiring to the signed-in user), W5 account deletion, W4 profile cosmetics, W1 group commitment
flow, W3 circle achievements, W6 DB chain verification (real Supabase stack: fresh + upgrade, 19/19 SQL files, 69 API checks),
W8 verifiable profile rewards, onboarding 7522ae5. RC tip ceefc33.
Running now: W9 (end-to-end flow on simulators against its own local Supabase stack, owns ONE simulator, no other heavy
simulator work until it reports), R1 (read-only security/privacy review of the new code), R2 (read-only architecture/
concurrency/UX review). Findings are batched and fixed after W9 (W9 touches product code too: merge its branch first).
After that: full UI suite on the final tip, serially; final report.
