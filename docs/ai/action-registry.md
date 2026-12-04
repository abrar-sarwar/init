# Action registry

## Conversational actions (`MiloActionKind`, ADR 0038)

What Milo can offer in a conversation. Availability comes from `MiloCapabilityRegistry` (what this build and this person
actually have); the gateway drops anything else. The model names a kind, a goal reference and a qualifier; InIt builds
the action (`MiloActionPlanner`) with its own numbers and the person confirms it in a native card (`MiloActionCard`).

| Kind | Needs | Qualifiers | Built by InIt as | Carried out (after a tap) by |
|---|---|---|---|---|
| `create_goal` | goals | | "set up a goal" card | `goals.generate` draft → proposal card → **Add this goal** |
| `adjust_goal` | goals, a goal | `easier`, `harder` | AdaptiveAccountability's computed target, else ~60% (5 → 3) / +1 step, bounded by per-period ceilings; reason shown | `GoalRepository.save`, refused if the target changed since |
| `start_focus` | focus sessions | `short` 15, `standard` 25, `long` 50 min (else the person's preference) | focus card | opens `FocusHomeView` preset; the timer starts on **Start** |
| `weekly_summary` | progress history | | `MiloWeekSummarizer` from the person's entries | read-only card |
| `add_reminder` | a reminder scheduler, a recurring goal | `morning` 8:00, `midday` 12:30, `evening` 19:00 (else preference) | reminder card | notification permission → `GoalSchedule.reminders` → save → `GoalReminderService.refresh` |
| `shared_goal` | membership of a circle, a goal | | card with the count of people with a related discoverable goal (`GoalMatchingService`: consent both ways, blocks respected) | opens `CreateGroupCommitmentView`; invitations happen there |
| `show_achievements` | achievements | | card | opens `AchievementsView` |

Never offered: deleting goals, messaging people, changing visibility or sharing, recording progress, booking anything.

## Proposals (`AIActionKind`, ADR 0033)

`AIActionKind` (`InItCore/AI/AIActionRegistry.swift`) lists everything InIt AI may ever propose.

| Action | Changes state | Implemented | How it happens today |
|---|---|---|---|
| `propose_goal` | yes | ✓ | `goals.generate` draft → `AIGoalDraftValidator` → proposal card → **Add this goal** or **Edit** (existing goal editor) → `GoalRepository.save` |
| `propose_goal_adjustment` | yes | ✓ | `AdaptiveAccountability` (deterministic) → card → **Change target** → `GoalRepository.save` |
| `explain_progress` | no | ✓ | `milo.chat` reply grounded in CONTEXT |
| `save_preference` | yes | ✓ | explicit "remember…" → memory card → **Remember** |
| `suggest_circle` | no | | roadmap (deterministic ranking already exists) |
| `propose_shared_commitment` | yes | | roadmap |
| `generate_focus_plan` | no | | roadmap |
| `suggest_reminder` | yes | | roadmap |
| `suggest_challenge` | no | | existing built-in `GroupChallengeIdeas` |

Honest status: the three implemented tasks return typed fields (`reply`, `intent`, `goal`), not a generic action
list, so `AIActionGate` is implemented and tested but not yet on a live path. It is the gate any future task that
returns actions must go through.

`AIActionGate.evaluate` rejects unknown kinds, unimplemented kinds, goal references that were not in the request
(the model only ever sees `g1…g8`; an invented or real UUID never resolves), missing references for goal actions,
and duplicates (already handled ids). State-changing actions return `needsConfirmation` until the person confirms.

The model has no tool calls and no write path: the gateway accepts only the task's JSON schema, and the app turns
that JSON into domain types itself. There is no way for model output to run code, SQL, shell commands, network
requests or database writes. Approvals are guarded against double submission (`pendingApprovals`,
`handledAdjustments`, `memoryDecided`).
