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

## Round 2 (after "make it not lag, and make the finale cinematic")

| Item | State | Evidence |
|---|---|---|
| Whole-onboarding smoothness | Measured with a display-link probe (`--ui-test-frame-probe`, debug only, no UI test polling the app). iPhone 17 simulator, 60 Hz, late = frame gap over 25 ms: welcome 1.1%, name 1.1%, interests 0.4%, Apple Health watering 0.0%, circles 0.7% | `frame-probe` runs, README numbers |
| Finale rendering | Drawing cost came from the tree and the crowd together (each alone was fine). Now three cached layers (back, tree, front) redrawn at unrelated steps and carried to the exact camera by a GPU transform, the tree sway a GPU rotation, text on its own 10 Hz clock. Measured the same way on the same simulator: **before 31-35% late frames (30 fps tick probe) -> 3%**; on the stricter 60 Hz probe **3.9-7.2% late, 0.5-1.1% over 50 ms** (the machine was shared with other builds, so it varies run to run) | `EndingFrameStats`, `FrameProbe`, `LifetimeProfile` (debug-only) |
| Cinematic finale | No bubbles and no fact lines. Four short title cards ("Every adventure begins with a seed." / "Keep showing up." / "Bring your people along." / "Look how far you could go."), then "Your adventure starts today." and "Good things grow together." and I'm InIt. Quiet day counter, letterbox bars, vignette, title scrim, dark-to-dawn-to-golden light with soft rays at the end. Cards dissolve one at a time | `TimelapseTimelineTests.combinedStory`, `OnboardingShowcaseUITests` (pass), `ui-final1/57-final.png` |
| Dark launch screen | Cold start no longer flashes white | `LaunchBackground` colour, project.yml |
| Interest icons | New cohesive set for the 12 approved categories | `render/interest-art.png` |
| Social scenes | Garden follows the choice: alone, friends, circle | `work/soc-*.png` |
| Peas | Face fades in, gentle swing, sparkle | code, `work/pea1.png` |

## Still not done or not verified

- **Full UI suites on compact and Pro Max were not completed.** A run of all 36 tests on standard and compact was started and stopped by me partway (about 14 tests each): on standard all 14 passed; on compact 12 of 14 passed, with two failures not yet diagnosed (`ChallengeTimerUITests.testFocusTimerRunsOnDurationGoal`: a goal row outside the scroll area on the small screen; `CirclesExploreUITests.testCreateCircleShowsInviteCodeAndAppearsInList`: onboarding helper). The Pro Max (iPhone 18 Pro Max) simulator exists but no suite was run on it.
- Targeted runs that pass on the final code (iPhone 17): `OnboardingShowcaseUITests` (both), `TourAndLeafUITests` full tour. Compact tour run passed before the last visual changes.
- Reduce Motion was not re-run for V4; the Google sign-out helper issue is unchanged (fixed on the integration branch, not here).
- Milo rig: only the watering pose was fixed; the other poses (carrying, planting, thinking) were not audited. Per-interest reactions already existed (flex, groove, focus, curious, sleepy, relaxed).
- Finale: the picture is still the earlier illustration under new light; friends tend plants but the crowd is the old sprite system. No new V4 screen recording or Instruments trace.
- Compact-device frame probe was not run (the compact simulator still has an older build).
