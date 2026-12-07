# Design system

Tokens live in `Packages/InItKit/Sources/InItDesignSystem`. Feature code uses `@Environment(\.colors)`,
`Typography`, `Spacing`, `Radius`, `Size` and `Motion`; no literal colours or fonts.

## Hierarchy (ADR 0042)

- One purpose and **one accented action** per screen. On a list of like actions, only the next one is accented
  (Today's check-in buttons: `.primary` on the next goal, `.soft` on the rest).
- Header buttons are `RoundIconButtonStyle(.soft)`. The exception is the single create action on Circles.
- Rows in a list are one title and one supporting line. Streaks, sources and stage names belong on detail pages.
- A progress bar appears only part-way. Nothing yet and done are said in words.
- A box is for something you can act on as one thing. Figures and lists of destinations sit on the page.
- Finished items are quieter than open ones.

## Buttons

| Style | Use |
|---|---|
| `.inIt(.primary)` | the screen's one action |
| `.inIt(.secondary)` | an equal alternative inside a flow |
| `.inIt(.tertiary)` | optional extras ("New challenge") |
| `RoundIconButtonStyle` | header and row actions |

## Containers

Goal rows and cards use `colors.surface` with a hairline border and `Radius.lg`. Quiet entry points (Focus) use
`colors.backgroundSoft` without a border. Compact list rows (a circle on Today, Profile destinations) have no box.

## Colour

Category tints are not used on goal rows (`IconBadge(tint: .neutral)`), so the accent means "act here".

## Milo

Chalkboard SE Bold for his dialogue only. A speech bubble appears when there is something to say.

## Not yet standardised

Corner radii and shadows on screens this pass did not touch (challenges, nutrition, wardrobe, achievements,
onboarding, settings), and icon sizes set inline on the Focus screens.
