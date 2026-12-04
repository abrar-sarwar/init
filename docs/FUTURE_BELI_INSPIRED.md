# Future feature: a Beli-inspired experience (planning only)

Status: **deferred** (stabilization Phase 12). Nothing in this document is built, and none of it is planned for the
current release. It records possible connections so a later product discussion starts from what InIt already has. The
product direction is deliberately left open.

## The idea in one line
Beli's loop is "rank what you tried, compare with friends, discover what they loved". The open question is whether a
loop like that, applied to *experiences that support someone's goals*, fits InIt's "we're in it together", without
becoming a restaurant app.

## What InIt already has that a feature like this could build on
| Existing piece | Where | Possible connection |
|---|---|---|
| Circles (shared through the server, ADR 0029) | `InItCore/Circles` | A circle's shared list of places or activities that helped ("our favourite trails"). |
| Goal matching and Focus 2.0 (ADR 0030) | `FOCUS_AND_MATCHING.md` | Discovering people with the same commitment could extend to discovering what worked for them. |
| Clips and journeys | `InItFeatures/Video` | "Start this journey" already turns someone's story into a private goal; a ranked list could be another journey source. |
| Cooking and nutrition commitments | `GoalSuggestionCatalog` ("Cook something new"), meal logging | Ranking recipes or meals you cooked, not restaurants, keeps the focus on the person's own habits. |
| Wrapped | `InItCore/Wrapped` | A year-end "your top five" is a natural, low-effort output of ranked items. |
| Achievements and challenges | `InItCore/Achievements`, `InItCore/Challenges` | "Try three new healthy recipes this month" as a group challenge, with optional ranking afterwards. |

## Possible directions to discuss (none chosen)
1. **Rank your own experiences toward a goal.** After a run, a hike or a new recipe, say whether it was better or worse
   than the last few. Private by default, and shareable to a circle. It needs no external places database.
2. **Circle lists.** A circle keeps a ranked list of places or activities members recommend. It reuses circle
   membership and server rules, and needs moderation.
3. **Places, Beli-style.** Restaurants, gyms and trails with rankings and discovery. This is the biggest scope, and it
   brings a places provider, maps, reviews, moderation and abuse handling. It's the furthest from InIt's core.

## Constraints any version must keep
- Goals and circles stay private by default. Health data is never used for ranking, discovery or ads (CLAUDE.md
  rules 4 and 6).
- No raw location history is shared. A place is something the person chooses to name, never something inferred from
  their location.
- Wellness and recovery goals are sensitive. Food rankings must not drift into dieting judgement or "good/bad food"
  language (see `WELLNESS_LIMIT_GOALS.md`).
- A new external service (places, maps) goes behind a protocol in `InItCore`, with an in-memory fixture, and needs an
  ADR before any dependency.

## Prerequisites before any of this starts
- The stabilization phases are complete and verified on a device: the goal system, Apple Health, check-ins,
  notifications and performance.
- A product decision on direction 1, 2 or 3, and who it is for.
- For direction 2 or 3: a server-side moderation and reporting plan.

## Open questions
- Is ranking motivating for goals, or only for consumption (food, places)?
- Does it belong in Explore, in Circles, or on a goal's page?
- What is the smallest experiment that would tell us whether people use it?
