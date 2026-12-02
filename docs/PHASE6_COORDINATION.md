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

## R1 security/privacy review findings (2026-12-02, none critical/high) to fix in the review batch
- F1 MEDIUM: 0027 `profilebanner:podpower` / `profileframe:finisher` are earnable by two accounts of one person in minutes via the legacy
  challenge path (`create_group_challenge`/`record_challenge_contribution` -> `challenge_finished_with_others` has no day/lead rules).
  Fix: strengthen `challenge_finished_with_others` (>= 2 contributors with >= 3 distinct contribution days each, >= 24 h lead) or source those
  rewards from the commitment rules; update tests and docs honestly.
- F2 MEDIUM: account deletion does not wipe many local stores (completions, circles, messages, blocks, challenges, collective, focus-rooms,
  group-commitments, circle-activity, sponsored-challenges, videos, media, local profiles, `profile-cosmetics-<uid>`, circle-achievement cache,
  circle celebration store, tutorial progress, focus timers, presence device id) while the sheet says everything is removed. Fix: wipers for all
  + a test that fails when any LocalStore key written in Sources has no wiper.
- F3 MEDIUM(docs): SECURITY.md/ADR 0023 overstate circle-achievement forgery cost (completed=true,value=0 counts as kept: calendar time + 2-3 accounts);
  no 0027 section. Reword honestly, document 0027.
- F4 LOW: server-side deletion succeeded but reported as signed-out leaves local data: add a 'deletion pending for <uid>' marker + wipe on next launch.
- F5 LOW: planner sends real value even for 'completion only' in non-together modes: send 0/completed instead.
- F6 LOW: ceiling guard (>= 10x target on >= 3 days) disqualifies honest over-achievers (evidence must never discount progress): clamp just under the ceiling.
- F7 LOW: `can_see_cosmetics` challenge_members branch lacks state filter (left/removed still see each other's cosmetics).
- F8 LOW: `claim_circle_member_reward` unthrottled; `circle_evaluation_runs` pruning only for callers of evaluate.
- F9 LOW: archive scheme of InIt-Development ships environment=development (fixtures, Developer Tools): forbid or assert.

## Update: server findings fixed in migration 0028 (branch fix-a-server-rules)
R1-F1 (legacy challenge path), F3 (docs), F6 (ceiling guard removed, day clamped), F7 (cosmetics visibility), F8 (claim throttle and run
pruning) and R2-H4 (commitments no longer in the legacy list, `respond_to_challenge(true)` refuses them), R2-M3 (weekly Together completes
'First one together': every judged full week met), R2-L2 (`-1` documented as the 'throttled' answer) are fixed server-side with
`supabase/tests/review_fixes.sql`; the Swift evaluator mirrors the rules. Client-side items stay with the client worker.

## R3: root causes of the four UI tests that fail on pristine main (read-only analysis, 2026-12-02; NOT yet confirmed by a run)
1. CirclesExploreUITests.testCreateCircleShowsInviteCodeAndAppearsInList: STALE TEST. Raw `app.buttons["circle.visibility.inviteOnly"].tap()` on a
   control below the fold (offscreen SwiftUI scroll content is not in the accessibility tree). The id exists. Fix: `UITestSupport.tap(...)`.
   The RC moved the section up so it probably passes there by luck; still harden.
2. DashboardUITests.testTodayFromEmptyToPopulatedAndRearranged: UNDETERMINED by reading (not the quantity-goal theory: the goal is a weekly completion
   goal 'Stretch'). Candidate: TodayViewModel.load() has no re-entrancy guard once loaded, so an older load can overwrite the summary after the check-in
   (a PRODUCT race: serialise/coalesce loads with a generation counter). Needs one run with an attachment/log after the tap.
3. DashboardUITests.testDeveloperPreviewsOfDashboardsAndCircles: FLAKY/STALE: ambiguous `navigationBars.buttons.element(boundBy: 0)` (RC already uses
   `screen.developerTools`' BackButton) plus an unwaited `today.costume.wardrobe .exists`. Fix: wait for it, scroll to it.
4. TrackingUITests.testAutomaticTrackingWithSampleData: STALE TEST. The Journey row uses `.accessibilityElement(children: .combine)` (1cb720f), so
   `staticTexts["Sample data (development)"]` no longer matches; also never scrolls. Fix: query any element whose label CONTAINS the text, after scrolling.
   Same on the RC (GoalDetailView has no diff).
The full-suite worker must apply the test fixes, run each, and for #2 reproduce and fix the product race if it is real.
