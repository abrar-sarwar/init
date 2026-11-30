# Autonomy policy

How the autonomous development council (`~/dev/council`) is allowed to work on InIt. The council
is the single authority for scheduling, agent assignment, verification, review, remediation,
checkpoints, budgets, local integration and human escalation. Source: `docs/MASTER_SPEC.md` §38–§41.

## Agent roles (verified capabilities, 2026-11-29)

| Seat | Interface | Roles |
|---|---|---|
| Claude Code | `claude -p --output-format json`, tool allowlist, `acceptEdits` | implement, review |
| OpenAI Codex | `codex exec --json`, `workspace-write` / `read-only` sandbox | implement, review (security, DB authorization, algorithms, tests) |
| Google Antigravity | `agy -p --output-format json`, headless soft-deny | **review only** (UI/UX, accessibility, product usability) until headless editing is independently verified |

No seat may use a permission-bypass flag, edit its own permission settings, or widen the allowlist.

## Execution cycle per task

select → verify dependencies and capability gates → checkpoint tag + isolated branch → implement →
deterministic verification → **freeze candidate commit** → independent review (reviewer ≠ implementer)
→ remediation (bounded) → re-verify → re-review → rebase onto `main` if it moved (re-verify **and**
re-review the rebased candidate) → fast-forward integrate → assert integrated commit == reviewed
commit → record state → next task.

## Integrity rules

- The commit that was reviewed is the commit that lands. A rebase produces a new candidate that
  must be re-verified and re-reviewed; prior approval is invalidated.
- Agents never edit `.council/`, `Config/Secrets*`, CI or permission policy. Changes to task
  definitions, acceptance criteria or quality gates are made by humans or reviewed independently.
- Tests may not be disabled, skipped or deleted to pass. The orchestrator flags test-count drops and
  skip markers to the reviewer; reviewers must reject such changes.
- Fixture-only implementations must be labelled as such and never presented as production features.
- The implementer never reviews its own work. Only when a single seat is available may self-review
  happen, and the orchestrator records that it was not independent.

## Escalation policy

Handled automatically: compile/test failures, ordinary bugs and review findings, local config
problems, provider rate limits (back-off), transient network failures, minor design choices.

Escalated to the founder (INBOX.md + Discord when configured): missing credentials or failed
authentication, administrator privileges, any purchase or paid service, security incidents or
privacy breaches, destructive actions, production deployment or App Store publication, major product
decisions not inferable from the spec, unresolved architecture conflicts, exhausted remediation
attempts or budgets, unavailable platform entitlements. First-round, remediable security findings
are fixed by the implementer; a finding that persists after remediation escalates. Active credential
exposure escalates immediately.

Escalations state: task id, problem, evidence, attempts made, why automation cannot proceed, the
exact human action, and whether other work continues. A blocked task never stops independent tasks.
Resolved items are marked resolved; duplicates are suppressed.

## Boundaries

No money, no publishing, no production deploys, no remote pushes, no third-party contact, no access
to unrelated personal files, no business-model changes, no final branding without founder approval.
Provisional branding is approved for engineering work.
