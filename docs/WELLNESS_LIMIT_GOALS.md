# Wellness commitments: what the goal model can and can't hold

Status: investigation, 2026-12-02. Nothing here changes the goal model. The follow-up below is
**not done** and should be its own piece of work.

## What onboarding offers today

Wellness suggestions are written to fit the model as it is. A goal means "reach this much per
period" (`GoalTarget.value` over a `GoalCadence`), so each is phrased as something you reach:

| Suggestion | Modelled as | Honest? |
|---|---|---|
| Go vape-free / smoke-free / nicotine-free | daily completion ("a day I did it") | Yes: a check-in for each free day. Nothing is claimed about quantity. |
| Take a break from alcohol | daily completion | Yes. |
| Drink less alcohol | **weekly count of alcohol-free days** (target 3, adjustable 1 to 7) | Yes: it measures days reached, which the model supports. It is not a consumption limit. |
| Cut back on screen time | daily completion ("stayed within my limit") | Partly: the limit lives in the person's head, not in the app. |
| Build a healthier routine | daily completion | Yes. |

These default to private (the wellness category is sensitive by default). Nothing promises a medical
outcome, and the wording avoids shame.

## What a real limit needs

"No more than 2 drinks a day" or "under 2 hours of screen time" is a **ceiling**, the opposite of
what every part of the model assumes. A ceiling goal is met by doing *less*, so zero progress looks
like success. That is the central problem, not a detail.

`target.value` is read in 17 files (progression engine, commitment calendar, consistency engine,
collective progress, challenges, reminders, Today and the check-in screens, the progress formatter,
Milo's rules, reels and the goal editor), plus the server schema:

- `supabase/migrations/0001_initial_schema.sql`: `goals_target_value_positive` and
  `goals_completion_target_check` assume a positive "reach" target.
- Anything that sums goals (circle collective progress, challenges) assumes more is better.

## Open product questions

1. **When is a ceiling day over?** With no data, "under the limit" is trivially true. The model needs
   a closed day: a check-in ("I stayed within my limit" or "I had N"), or automatic data for that
   whole day. Without it a goal would reward doing nothing, which conflicts with the rule that missing
   evidence is never framed as success or dishonesty.
2. **Is a limit a goal or a log?** Consumption could be a *log* the person fills in, with the limit as
   a reference line, rather than a goal whose progress goes up.
3. **Sharing and challenges.** A ceiling must never be ranked or summed as if more were better.

## Recommended follow-up (separate work)

1. Add `GoalTarget.direction` (`atLeast` by default, `atMost`), with a tolerant decoder so every stored
   goal stays `atLeast`.
2. Add a migration for a `target_direction` column (default `at_least`), relax the positive-value check
   only for `at_most`, and update the Supabase goal mapping.
3. Make "met" a single function used everywhere, taking the direction and whether the day is closed.
4. Exclude `atMost` goals from collective sums, challenges and rankings.
5. Goal editor and check-in copy for limits ("You had 2. Your limit is 2."), with no shame wording.
6. Tests for every engine that reads `target.value`, and for decoding old goals unchanged.

Until then, prefer the shapes in the table above: they are measurable and safe in the current model.
