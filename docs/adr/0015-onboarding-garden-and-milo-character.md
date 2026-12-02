# ADR 0015: Onboarding is one growing garden, and Milo is a drawn character system

**Status:** Accepted · 2026-12-01

## Context
Onboarding was a column of separate screens, each with Milo beside a speech bubble, and interests
were a grid of icon pills. Milo was a round blob with dot eyes and capsule arms, so poses could
only tilt or bob the whole body. The product brief asked for a continuous, memorable story
("We grow together") and a recognisable mascot, without new dependencies.

## Decision

### Milo
- One renderer still draws every Milo (`MiloAvatarView` → `MiloFigure`), so pods, Today, the
  wardrobe and share cards all get the new character.
- **Silhouette:** a pea that leans: a little narrower and further left at the top, fuller at the
  lower right, flatter underneath (`PeaBodyShape`). It keeps the old body's box, so every wardrobe
  piece still fits.
- **Signature:** a curling pea tendril with one leaf grows from his head (`MiloSprout`). It hides
  under a hat or an outfit that has headwear.
- **Rendering:** a flat fill, one flat shade crescent and a darker outline in his own colour. No
  gradients, gloss or highlights.
- **Limbs:** curves from shoulder to hand (`MiloLimbs`), so an elbow can bend. Poses are real
  gestures: watering, carrying, planting, flexing, grooving, leaning back. Props are vector
  drawings: `MiloSeed`, `MiloWateringCan`.
- **New animation states:** `sitting`, `watering`, `carrying`, `planting`, `watching`, `flexing`
  and `grooving`, with matching `MiloCue`s. A repeated arm gesture has its own clock
  (`MiloPose.gesturePeriod` / `MiloMotionSample.gesture`), so arms move without the body bobbing.
  Under Reduce Motion every pose holds its expression and stops.

### The garden
- `GardenState` (design system, pure value): planted, stem growth, one leaf per interest keyed by
  the interest's id, bud, support cane, companion peas, pod.
- `OnboardingViewModel.garden` *computes* the state from the person's actual answers and the
  current scene. Nothing about the garden is stored or animated on its own, so it cannot disagree
  with the selection. Going back, resuming a draft or relaunching gives the same picture.
- `GardenView` draws it in a 360 × 230 design space. It frames only what has grown (plus headroom
  for Milo's bubble), so the band gets taller as the plant does. Growth animates by trimming the
  stem path; under Reduce Motion it simply appears.
- The welcome screen (before sign-in) draws the same garden, with Milo walking in, planting the
  seed and turning to wave. Onboarding then starts with the seed already in the soil.

### Scenes
- **Flow:** `OnboardingScene.flow` = meetMilo, name, interests, firstGoal (with the commitment's
  rhythm), appleHealth, circles, **friends**, ready.
- **`participation` is retired as a step.** How to grow is chosen inside `circles`, and it is
  optional. The case stays so drafts from earlier builds decode; they resume at `circles`.
- **Interests:** "What do you want to grow?" offers nine illustrated interests first and the rest a
  tap away. Each interest has its own vector illustration (`InterestArt`, one style, 17 keys
  matching `GoalCategory`) with a short reaction to being picked. Milo answers every pick with a
  gesture (`MiloInteractionEngine.cue(for:)`), but speaks only on the first pick of an interest
  with its own line, and once when the list gets varied.
- **First goal:**
  - A daily commitment's days are chosen in place (every day, weekdays, picked days, every few
    days). They are saved as `GoalSchedule`, with the time zone the goal was made in.
  - The outfit the goal could earn is shown, locked ("after 30 days of showing up"). Nothing is
    awarded.
- **Friends:** "Find my friends" presents `FindFriendsView`. The Contacts prompt can only come from
  there, after that tap. Without a backend (`contactMatcher == nil`), the step says plainly that
  finding friends isn't available, and offers "Maybe later".
- **Milo's speech:** uses the app's rounded system font. The brief asked for Chalkboard SE; the
  owner confirmed the rounded font on 2026-12-01.

## Consequences
- **Retired code:** `OnboardingVine` and the old participation scene are gone.
  `ParticipationScene.title` remains as a wording helper for the profile chip.
- **UI test entry:** the welcome's ways in are behind "Let's grow" (`auth.start`) and "I already
  have an account" (`auth.signIn`). UI tests use `UITestSupport.openSignUp` / `openSignIn`.
- **Design sheets:** `INIT_RENDER_DIR=… swift test --filter 'RenderSheetTests|MiloRenderTests'`
  renders the character sheet, the interest illustrations, the garden story and the wardrobe
  gallery for review.

## Addendum: stable leaves and the time-lapse ending (2026-12-01)

### Leaf placement bug and fix
Leaves used to take their side and height from their index in the array (`index % 2`, spread over
`count`), and were drawn by rotating a pre-drawn leaf and then mirroring it with `scaleEffect(y:)`
applied *after* the rotation. Two consequences: adding or removing an interest moved every other
leaf and flipped its side, and mirroring in screen space made left-hand leaves point downwards.
Now a leaf owns a **slot** (`GardenState.Leaf.slot`, held by `OnboardingViewModel.leafSlots`): the
slot alone decides height, side, a small deterministic angle/length variation, and the leaf is
drawn from explicit geometry (`LeafGeometry`) with no mirroring. A freed slot is reused, so
deselect/reselect never duplicates or moves another leaf. Leaves unfurl with a spring after their twig
extends; Reduce Motion shows them at once.

### The ending
- `OnboardingScene.ready` is now the flourish (friends gathered, "Look what we've grown."), then
  `OnboardingEndingOverlay` takes the screen: a time-lapse from Day 1 to Day 1,000,000,000 of the
  same tree (`LifetimeScene`, one `Canvas`; distant Milos are flat sprites), then "Big things grow
  from small beginnings." / "Your journey starts today." and "I'm InIt".
- Mandatory: no skip, no back, nothing underneath is reachable, and the button does not exist until
  the end. The clock is `OnboardingViewModel.endingStart`, so interruptions resume by time.
- `TimelapseTimeline` is pure (pacing, day counter, haptic times). Reduce Motion gets a shorter
  sequence of still pictures, no sway, floating leaves or bobbing.
- Haptics are decided in `OnboardingHaptics` and played from single pulses; none while the counter climbs.
- This is an imagined future, labelled by its own copy; nothing in it is the person's real progress.
- **Milo's speech is Chalkboard SE Bold again** (`Typography.script*`, one place), superseding the
  rounded-system-font decision above after the owner's later request. Only Milo's dialogue uses it;
  questions, answers, buttons and navigation stay in the system face. The custom sizes track Dynamic
  Type (`relativeTo:`); checked at Accessibility 3 in the bubble with no clipping.

### Leaf pairs, the finale, and the foreground-active clock (2026-12-01, later)
- Every interest grows a **node with a branchlet and a leaf on each side** (`GardenState.leafSides`),
  not one leaf on alternating sides.
- The billion-day finale is a pea-tree ecosystem: tapered branches with sub-branches and leaf
  clusters, pods on stalks, treehouses on ropes, three generations of smaller trees, garden beds,
  huts, clouds, and a crowd placed once without overlap. The camera is width-aware so the person's
  Milo is never cropped.
- **The ending's clock counts foreground time only** (`OnboardingViewModel.endingElapsed`,
  `endingSceneActivity`). Backgrounding pauses it, so it cannot be skipped; haptics are edges of
  that clock and are never replayed.
- Developer Tools (DEBUG only) can hold the ending at named moments (Jump menu, scrubber) for
  review. Verified absent from the Release-Production binary.
