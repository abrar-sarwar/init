# ADR 0035: Objectives, supporting commitments and similar goals

- Status: Accepted (stabilization Phases 3 and 4)
- Numbering: 0033 and 0034 are taken by other active branches (AI foundation, notification system).

## Context
People name outcomes ("Lose weight", "Be more productive") that aren't commitments they can keep today. They also make
the same commitment twice under different names ("Walk 10,000 steps", "Daily step goal").

## Decision
- **Recognition is rule-based** (`GoalObjective.recognize`). It needs an improving verb ("improve cardio", not
  "Cardio"), and a name that already states an amount and unit is a commitment, never an outcome. There's no AI
  integration and the app doesn't claim one. A model could later add value for phrasing outside the rules; it would go
  behind the existing `MiloGuidanceProviding` boundary.
- **The link is one optional field**: `Goal.objectiveID`, decoded with `decodeIfPresent`. There's no new table, no
  migration, and no project-management hierarchy. It only shows a relationship and never changes how either goal is
  counted.
- **Nothing is created without a pick.** Milo's commitments start unselected. An existing goal that covers one is
  offered as "link it". Linking sets only `objectiveID` on that goal; its target and progress are untouched.
- **Similar goals** (`GoalSimilarity`) compare what is measured (tracking source, then unit, then a word in the name)
  and the rhythm. They only warn: edit the existing goal, use it, create a separate one, or cancel. Goals are never
  merged. A daily step goal and a weekly running goal aren't similar.
- **One check, every path.** The goal editor checks before saving. Milo's chat and clip journeys send a similar
  proposal to the editor instead of saving it, so they share one dialog. Onboarding keeps its existing same-title
  reuse, and a typed outcome there swaps the idea list for the objective's commitments.
- **Weight** reuses the existing weight plan: optional current and target weight, trend chart, Apple Health import and
  manual weigh-ins. The weight objective offers that setup without requiring it. The advice is a daily "Eat balanced
  meals" check-in, with no calories or meal logging.

## Consequences
- Old goals decode unchanged. Personal goals stay on the device (see the goal-sync requirements in the report).
- The word lists are deliberately small, and they will miss phrasings. A miss means no suggestion, never a wrong
  goal.
