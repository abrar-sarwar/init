# Goal matching and Focus Mode 2.0

Branch `feature/goal-matching-focus` (worktree `~/dev/init-focus`), based on `release/accountability-rc1` at `ff3a410`.
Decision record: `docs/adr/0030-goal-matching-and-focus-2.md`. Not pushed, not merged, no hosted migration applied.

## What exists

### Goal matching (InItCore/Matching, InItFeatures/Matching)
| Piece | What it does |
| --- | --- |
| `ActivityTaxonomy` | Domains, families and leaf activities with aliases (running, gym, studying, coding, reading, ...). Data, not logic. |
| `GoalFeatureExtractor` | Title/description → concepts, area, measure, weekly size, sessions per week, limit and sensitivity flags. |
| `GoalMatchingEngine` | Identical / compatible / related, scored 0–1. Identical needs both sizes known and close. Suggestions need compatible and 0.6+. A semantic model can plug in (`SemanticSimilarityProviding`) but cannot clear the threshold alone. |
| `DiscoverabilityPolicy` | A goal publishes a derived signal only with `Goal.matchingConsent == .allowed`. Sensitive goals publish their area only. |
| `GoalMatchRanker` | Drops blocked people, the viewer, dismissed pairs; ranks by relevance, closeness, freshness and past engagement. One match per person. |
| `CircleCommonGround` | "Things we have in common": an area shows only with two or more discoverable people, never a sensitive one. |
| `GoalMatchingService` | Publish/withdraw, matches, Today's single suggestion, dismissals, shared-commitment draft and creation through `GroupCommitmentRepository`. |
| UI | Consent toggle in the goal editor; animated `GoalMatchDiscoveryView` after saving a goal; `TodayMatchCard` (at most one); `CircleCommonGroundSection` in circle overviews; `SharedCommitmentEditorView`. |

### Focus Mode 2.0 (InItCore/Focus, InItDesignSystem/Focus, InItFeatures/Focus)
| Piece | What it does |
| --- | --- |
| `FocusPlan` | Quick, Pomodoro (rounds, long breaks, custom), Deep, Stopwatch, Shared. |
| `FocusClock` | Pure state machine on a steady plus a wall timestamp. Phase, remaining, focused and break seconds are derived. Survives backgrounding, force quit, restart and clock changes. `joinOffset` lets someone join a room mid-session without being credited for earlier time. |
| `FocusSessionController` | Start, pause, resume, skip break, end; saves on every change; restores on launch; mirrors to a shared room (server clock) and carries on alone when offline; logs progress once per session; publishes achievement events; builds the room roster with the same privacy rules as pods. |
| Scenes | `FocusSceneView` draws six environments in code (flat colours, no assets). Sky, plant and rain follow the session; Milos from the room roster sit in them (up to 6 drawn, then a count). |
| Screens | `FocusHomeView`, `FocusSessionView`, `FocusEnvironmentPicker`, `FocusCompletionView`, `FocusStatsView` ("Focus Wrapped"). Old Lock In identifiers (`lockin.*`) are kept. |
| Audio | `AmbientSoundPlayer` generates white, brown and rain-like noise on the device. Never autoplays; follows the silent switch; stops for calls. |
| Rewards | Nine achievements through the existing engine (`focus-five-hours`, `deep-work`, `focus-days`, `academic-comeback`, `focus-together`, `study-buddies`, `locked-in-together`, `whole-pod`, `library-legends`). Environments unlock from them and are never taken back. They are rated common or uncommon on purpose: a rare or better achievement must hand out a Milo item, and new wardrobe pieces (matching outfits, study accessories) are Milo art, which is a separate task. Titles that would clash with existing ones were changed ("Focus Together", "Five Hours In"). |
| Notifications | `LocalFocusNotifier`: break and end-of-session alerts, requested on the first session start. |

### Backend (migration 0030, local only)
`goal_signals` (RLS: owner, friends and circle-mates, never across a block; sensitive rows area-only; concepts limited to the taxonomy so free text can't be stored),
`discoverable_goal_signals()` RPC (adds friend/circle closeness), `match_dismissals`, `focus_session_records` (owner-only; counts and times only),
and the nine achievement seed rows. All tables cascade on account deletion. `SupabaseGoalDiscoveryRepository` talks to it, wired only when the backend is configured.

## Verification (this machine, 2026-12-02)
- Package tests: 519 core, 240 features, 52 persistence/other, all pass (matching engine 23, matching service 10, focus clock 19, focus stats 5, session controller 10, achievement catalog and seed contracts, schema contracts).
- SQL (disposable local Postgres, migrations 0001-0030): `goal_matching.sql` 27 checks, plus `circle_identity`, `achievements`, `rewards`, `group_commitments`, `authorization_hardening` still pass.
- UI tests on a simulator created for this work: `testPreviewsOfEveryScreen` (ten screens from sample data, including the customize and invitations-sent steps) and `testSoloFocusSessionInTheRunningApp` (real session: start, pause, resume, finish, completion, stats).
- Lint and format clean. Screenshots are in `~/dev/focus-matching-screenshots/` (200-209 from sample data, 210-214 from a real session in the running app).

## Needs a real device
- Break and end-of-session notifications while the app is closed or the phone is locked (permission prompt, time-sensitive delivery).
- Background timer restoration after the system, not Xcode, kills the app.
- Ambient audio with the silent switch, headphones unplugged, and an incoming call.
- Two real accounts on two phones in one room, with a poor connection (reconnect).
- Dynamic Type at the largest sizes and VoiceOver reading of the clock and room status.

## Not built, and why
- **Live Activities, Dynamic Island, Lock Screen timer, widgets.** They need a widget-extension target and entitlements this project does not have. The clock already exposes the planned end and the next phase change (`plannedEnd`, `nextPhaseChange`), which is what an activity would read.
- **App blocking.** Not claimed: no Screen Time entitlement exists.
- **Deep links to a room** (`init://focus/<room>`): needs a URL scheme and routing in the app shell.
- **Café and forest sounds.** Would need licensed recordings.
- **Friend profile and commitment detail recommendation surfaces.** The service and the Today, circle and Focus surfaces are done; two lower-traffic spots are not wired.
- **Realtime for rooms.** The controller polls every five seconds while a room is open; Supabase Realtime is not subscribed.

## Backend deployment requirements
1. Review and approve `0030_goal_matching_focus.sql`; apply to a local stack first (`scripts/db-test.sh <container> supabase/tests/goal_matching.sql`).
2. Nothing else must change on the server: the app only reads and writes the person's own rows and calls the RPC.
3. Until 0030 is applied the app still works: signals are not published and matching finds nobody.
