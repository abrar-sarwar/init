# Action registry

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
