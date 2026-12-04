# InIt AI: integration plan

Status on 2026-12-04. This is a plan only: nothing has been merged, and no other branch or worktree was changed.
The audit was read-only (`git merge-tree` and 3-way merges on scratch copies).

## Where things stand

- The first AI commits are **already on main** through PR #2: migration 0031, ADR 0033, the gateway, the `ai`
  dependency and `AI_MODE`. Main has `AI_MODE = off`.
- This phase adds work on top, in `feature/init-ai-foundation`:
  - grounding and typed actions;
  - migration **0040**, which fixes the `ai_settle` lock order;
  - ADR **0038**.
  Main has changed no AI file since, so merging main into this branch is clean.
- Numbers agreed with the release/friends-beta session:
  - AI: migration 0040, ADRs 0033 and 0038;
  - notifications: 0032 and ADR 0034;
  - stabilize/settings: 0033;
  - beta: migrations from 0041, ADRs from 0039.

## Conflicts and incompatibilities

| With | What | Resolution |
|---|---|---|
| release/friends-beta, stabilize/core, stabilize/settings | `MiloView.swift`, one hunk: both add a `.sheet` | Keep both: beta's goal-editor review sheet and AI's action sheet |
| feature/notification-system | `AppContainer.swift`, the data-wiper list | Keep both entries: `miloPreferences` and `notificationBook` |
| any | `docs/adr/README.md` | Keep every entry |
| release/friends-beta (domain) | `GoalTarget.countsOncePerDay` is part of equality | Milo's adjustments must copy it from the goal (`MiloActionPlanner`, `AdaptiveAccountability`), otherwise a change could reset the counting rule |
| release/friends-beta (domain) | `Goal.targetSince` is set when a target changes | Milo's confirmed adjustment (`MiloViewModel+Actions.adjust`) must set it too |
| release/friends-beta (behaviour) | `approve()` opens the goal editor when a draft looks like an existing goal | Compatible: AI drafts still go through `approve()` |
| feature/notification-system | Reminder planning extended (`ReminderPlanner`, `LocalGoalReminderScheduler`) | Compatible: the reminder card uses `ReminderScheduling` + `GoalReminderService.refresh`, which exist on all of them |
| stabilize/settings | New sectioned Settings screen | After it lands, add a "Milo and AI" row that opens `AISettingsView` (today it's reachable only from Milo) |
| health, social, redesign worktrees | Hundreds of commits behind; heavy overlap in Milo files | Don't integrate until rebased; `GoalProposal` and context gain fields there |

No other branch adds its own Milo chat, AI gateway, preferences store or reminder scheduler. The notification
branch's `NotificationIntelligenceProviding` is rule-based and separate. Connecting it to the AI gateway later
would need its own ADR.

Account deletion: every AI table cascades from `auth.users`, and no branch changes `delete_my_account`.

## Order (AI stays off throughout)

1. **The owner approves.** Then merge main into `feature/init-ai-foundation`. This is clean.
2. **Into release/friends-beta**, once the beta session has committed its own work:
   - resolve `MiloView`: keep both sheets;
   - apply the `countsOncePerDay` / `targetSince` changes above, with tests;
   - run `make package-test` and the Milo UI tests with `AI_MODE=off` and `AI_MODE=mock`.
3. **feature/notification-system:** keep both lines in the `AppContainer` wiper list, and keep both sides in the ADR
   README.
4. **stabilize/settings:** then add the AI settings row.
5. **Before AI is on for anyone else:**
   - the privacy and provider review;
   - apply migrations 0031 and 0040 to the hosted project;
   - deploy the function with secrets;
   - set the gateway key hash;
   - keep `AI_ENABLED` false until checked;
   - then switch on per build (`AI_MODE = gateway`).
   Each of these needs the owner's explicit approval.
