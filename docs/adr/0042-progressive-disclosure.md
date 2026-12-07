# 0042. Screens show the essential; the rest is one tap away

## Context

A user said: "There's too much going on on the page. There's a lot for me to look at, and it overwhelms me a
little." On Today the first commitment started below the fold, under Milo, three statistics, a New goal button, a
Focus card, the week strip and a Check in bar that repeated the buttons on the goal rows.

## Decision

- Each screen has one purpose and one accented action. Repeated controls are removed, not restyled.
- Today is: date and greeting, Milo with one progress line, commitments, Focus, then the person's sections.
- The week opens from the date. Recent activity and Weekly recap are off by default (Edit Today turns them on).
  Until a person chooses tiles, a tile that only repeats a goal row is not drawn.
- A saved arrangement keeps showing everything it showed. The new defaults apply only where nothing was saved.
- Milo speaks when there is a reason: no goals, all done, a reaction, or an InIt AI check-in.
- Nothing is removed from the app. `docs/UI_SIMPLIFICATION.md` lists where each moved thing went.

## Consequences

The week, circle creation and focus options each cost one more tap. Whether people find them is not known until
real people try it. This replaces the earlier direction of a dense, information-rich Today (ADR 0037 still holds
for how the arrangement is stored).
