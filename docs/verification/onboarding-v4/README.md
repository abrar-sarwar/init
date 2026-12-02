# Onboarding V4: progress record

Branch `feature/onboarding-v4`, branched from the verified V3 commit `47c9464`. Not pushed, not merged, kept
out of the release candidate. Large files (screenshots, recordings, logs, traces) are local only.

## Done, and how it was checked

| Item | State | Evidence |
|---|---|---|
| Dark Matcha default, light optional | Every install and every user with no stored choice gets dark. Profile has Appearance: Dark / Light / Match device. The dark palette already matched the reference (#101612 background, #B5D975 accent), so it was reused, not re-invented | `AppearancePreferenceTests`; dark in every frame below |
| Living garden environment | `OnboardingGardenScene`: a cached static layer (sky, glow, moon, three hill ridges, background trees, flowers, mushrooms), one ambient layer at 15 fps (3 clouds, 12 fireflies, 4 leaves, 26 grass blades), paused under Reduce Motion or when inactive; light warms with onboarding progress. Persists across scenes | frames in `work/` (`env2-name`, `w-late2`); real-app UI runs |
| Welcome | "Small steps. Big growth." with the supplied copy; seed, Milo walks in, seed sprouts, hello then "Whatever you're working toward, we're InIt together."; one primary "Let's grow" and "Already have an account? Log in"; ways in rise as a card; tapping Milo waves or jumps and says a short line; any tap skips the intro; no head leaf for a new person | `OnboardingShowcaseUITests.testWelcomeEntrance`, `AuthOnboardingUITests`, `work/w-late2.png` |
| Plant | Thick tapered stem, bigger veined two-tone leaves, no support cane, no unrequested purple bud; stem height follows its leaves (it used to jump to 80% on the first commitment). Slots, alternation and pea places unchanged | `GardenSlotTests`, `work/plant1.png` |
| Copy | "What would you like to start growing?" (was singular); page title "Choose what to plant" | `MiloInteractionTests`, screenshots |
| Habit education + finale | The standalone screen is removed (old drafts saved there resume at the ending). One narrated Day 1, 7, 30, 66, 100, 180, 365 sequence; Milo's line at each stage; the counter runs continuously; Day 365 by about 11 s and the button by about 15 s in total; warm golden-hour wash from Day 66; treehouses removed, crowd 60 to 14, no bare stem pole, light bubbles on the sunlit scene. No skip button (there never was one; tapping does nothing) | `TimelapseTimelineTests.combinedStory`, `OnboardingShowcaseUITests.testGrowingThroughOnboarding` (passes), `work/fin2-*.png` |
| Apple Health step | When no commitment can be counted: one sentence and a plain Continue, no disabled Connect button | `AppleHealthOnboardingUITests` (both pass), updated `assertAppleHealthStep` |
| Watering | Found a real bug: Milo never reached the watering pose on this step (his opening reaction settled into the previous scene's pose). Fixed; the can is larger and at his hand and he pours onto the plant | `work/water3.png` |
| Username screen | The live profile preview is now a card | code, screenshots |

Package tests pass (`swift test`). UI tests passing on the final code: `OnboardingShowcaseUITests` (both),
`AuthOnboardingUITests` (all three), `TourAndLeafUITests` full tour, `AppleHealthOnboardingUITests` (both),
all on the iPhone 17 simulator. The Google sign-in test still fails at `profile.signOut` "never became hittable",
the helper problem already fixed on the integration branch (`66ac1b1`, `3d0dbf1`).

## Not done

- **Custom interest icon redesign.** The existing illustrated icons were kept (rounded, outlined, consistent
  palette); they were not redrawn as a new set, and the selected-tile spring animation was not re-done.
- **Milo rig audit** beyond the watering pose (limb attachment, per-state transitions, looking toward objects,
  the new state-machine list). Not started.
- **Pea sequence** (bud, face fading in, swing, sparkle), tap a pea to highlight its commitment, and the
  walk-to-the-plant watering approach.
- **Social scenes**: the circles and friends scenes are visually unchanged; the "your account on InIt's server"
  wording was not revisited; the overlapping-text-during-transition investigation was not done.
- **Day 365 finale**: the lighting is a warm wash on the existing fixed light illustration, which is a bright
  scene after dark onboarding. Friends do not carry plants or watering cans, there are no butterflies, and the
  camera zoom is the existing one. The scene is not re-lit as a dark garden.
- **Tour on compact**: pause and Skip still overlap the app's header on the 375x667 screen.
- **Performance**: the finale's late-frame rate is **not improved**: simulator median 33.3 ms (30 fps budget),
  p95 66.7 ms, **30% late frames** (V3: 28%). The cost is the full tree and crowd being redrawn each frame; the
  Time Profiler (V3 trace) points at `TreeArtist.drawHero`, `MiloFigure ==`/body and `fillLeaf`. The fix needed
  is to cache the tree as an image layer and animate only sway and the crowd; not done. These are simulator
  numbers (Mac CPU), not a device. The new environment layer was not profiled separately.
- **Verification**: compact and Pro Max runs, Reduce Motion run, a V4 screen recording and a V4 Instruments
  trace were not repeated for V4.
