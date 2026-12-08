# UI simplification

Branch `feature/ui-simplification`. Decision: [ADR 0042](adr/0042-progressive-disclosure.md).
Feedback that prompted it: "There's too much going on on the page... it overwhelms me a little."

## What the audit found

- **Today:** the first commitment was below the fold, under a Milo card with three statistics and New goal, a Focus
  card, the week strip, and a Check in bar that repeated the row buttons. Tiles repeated goals; recent activity ran
  five lines.
- **Circles:** chips, two large buttons and a redundant "Joined". A circle page led with garden copy and empty states.
- **Profile:** a stack of cards, a second Settings row and a duplicate Milo toggle.
- **Milo:** four tiles repeating the composer, chips and toolbar.
- **Focus:** modes, note and audience all shown at once.
- **Hidden actions (bugs):** Explore's "Start this journey" sat behind the tab bar, and the check-in sheet's "Log it"
  sat under the number pad, which has no Done key.

## What changed, and where things went

| Screen | Moved or removed from view | Where it is now |
|---|---|---|
| Today | week strip | tap the date |
| Today | New goal button | "+" in the header (a large button when there are no goals) |
| Today | Check in bar | the button on each goal row |
| Today | three statistics | one "N of M done" line |
| Today | recent activity, weekly recap | off by default; Edit Today turns them on |
| Today | tiles that repeat a goal row | hidden until you choose your own tiles |
| Goal rows | streak, data source | goal page |
| Circles | Create / Use a code | "+" menu |
| Circle page | garden explanation | VoiceOver hint |
| Circle page | Members tab | "See all members" opens it as its own page (requests, leaderboard, invite code, leave) |
| Profile | Settings row, "Show my Milo" | gear; Settings |
| Profile | destination cards | one list; archived goals expand in place |
| Milo | four tiles | composer, chips and toolbar ("My journey" is in the toolbar menu) |
| Focus | modes, goal, note, audience | "Options" |

Saved Today arrangements are not changed. No data, backend or database changes.

## Needs real users

None of this has been tried with people. Unknown: whether they find the week, circle creation and focus options
one tap deeper, and whether Today actually feels calmer to the person who gave the feedback.

Not touched: Settings, new goal, wardrobe, challenges, nutrition, onboarding. The circle page header still has
chips and three tabs. The before/after circle image predates the Members tab removal.

## Before and after

Each image is before (left) and after (right), iPhone 17 simulator, local test account.

![Today](verification/ui-simplification/today.jpg)
![Today after a check-in](verification/ui-simplification/today-checked.jpg)
![Circles](verification/ui-simplification/circles.jpg)
![Circle page](verification/ui-simplification/circle.jpg)
![Explore](verification/ui-simplification/explore.jpg)
![Milo](verification/ui-simplification/milo.jpg)
![Profile](verification/ui-simplification/profile.jpg)
![Focus](verification/ui-simplification/focus.jpg)

Today on iPhone SE, iPhone 18 Pro Max, and iPhone 17 at an accessibility text size:

![Sizes](verification/ui-simplification/sizes.jpg)

## Test results (2026-12-07)

- `make package-test`, `make lint`, `make build`: pass. One Reduce Motion pixel test failed once under load and
  passed on rerun.
- App-host tests pass. UI tests were run in several batches, not as one clean full run.
- UI tests that fail here **and on untouched `main`** with the same assertion or hang: three
  `CircleIdentitySurfaces` tests, `FocusMatching` solo session, `GoogleSignIn`, `Settings` photo and sections, both
  `Tracking` tests, all three `TourAndLeaf` tests.
- Hosted-backend and on-request tests were skipped.

## Not verified

- The first-run tour: its tests hang on `main` too, and two of its spotlight targets moved (New goal, circle
  actions). **Walk through it by hand before shipping.**
- On iPhone 18 Pro Max the screenshot walk failed at saving a circle, so circle screens are unchecked at that size.
- VoiceOver by ear, Reduce Motion by eye, a physical iPhone, and performance beyond the existing tests.
- Dynamic Type was looked at on Today only.
