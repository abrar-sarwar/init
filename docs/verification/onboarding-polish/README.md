# Onboarding polish: verification record

Branch `feature/onboarding-redesign`, worktree `~/dev/init-onboarding`. Everything in this folder was
produced by running the app or its tests; nothing is a mock-up. A frame counts as "visually verified"
below only if it was opened and looked at.

Large files (`*.png`, `*.mp4`, `*.log`) are kept in this folder but are git-ignored; the README, the integration report and the file lists are tracked.

## What is here

| Folder / file | What it is |
|---|---|
| `sim-large/` | Real-app frames of the ending on iPhone (402×874 pt): `light-*` (Flourish, Day 1 to Day 1,000,000,000, Message 1, Final), `reduced-*` (Reduce Motion), `xxl-*` (Accessibility 3 text), `interruption-*` (after backgrounding) |
| `sim-light/` | Light-mode walkthrough from the welcome screen through Today (`41`–`58`, `01`–`13`) |
| `sim-dark/` | The same walkthrough with the simulator set to dark appearance |
| `recording/onboarding-full.mp4` | Screen recording, 155 s, 1206×2622: the two walkthrough tests back to back (welcome entrance; sign-up through the live ending to Today). Sampled frames in `recording/frames/` confirm it shows the real app (including the time-lapse mid-count and swaying). 128 MB, so local only |
| `render/` | Package-rendered sheets: garden growth (`garden-story.png`), time-lapse milestones (`timelapse.png`), full-size frames (`frame-*.png`) |
| `before-ac1c9a1/` | The same moments before this round (leaf layout, ending) for comparison |
| `INTEGRATION.md`, `integration/` | Integration readiness and the file lists behind it |
| `*.log` | `xcodebuild` output for each run |

How the frames were captured: Developer Tools (debug builds) has an ending **Jump** menu and scrubber
that hold the ending's clock at named moments (Flourish, Day 1 … Final). The UI test
`OnboardingEndingCaptureUITests` drives it, so every frame is reproducible. Controls and the
`--ui-test-ending-time` launch argument are `#if DEBUG`.

## Results

| Area | Result | Evidence |
|---|---|---|
| Package tests | pass (all suites) | `make package-test` |
| Lint | clean (swiftlint is not installed here) | `make lint` |
| iOS builds | Debug, Release-Development and Release-Production build | `xcodebuild` |
| Debug-only controls absent from production | **Release-Production binary contains none** of the scrubber, `debugEndingOverride` or `--ui-test-ending-time` strings. Release-Development keeps Developer Tools, as it already did | `strings` on the built app |
| Leaf pairs, both sides | each interest grows a node with a branchlet and leaf on **each** side; verified in render sheet and unit tests (slots, sides, orientation) | `render/garden-story.png`, `GardenSlotTests` |
| Ending, all milestones, light | Day 1, 5, 10, 30, 100, 1,000, 1,000,000,000, message, final inspected in the real app | `sim-large/light-*` |
| Reduce Motion | shorter complete sequence, still pictures, no sway; inspected | `sim-large/reduced-*` |
| Large Dynamic Type | found a real overlap (below), fixed, re-captured | `sim-large/xxl-*` |
| Dark mode | full walkthrough in the simulator's real dark appearance, inspected | `sim-dark/` |
| Backgrounding the ending | 30 s in the background during the flourish and again mid-time-lapse skipped nothing; counter was still mid-sequence on return; the clock only counts foreground time | `OnboardingInterruptionUITests` (pass), `sim-large/interruption-after-return.png`, `OnboardingEndingClockTests` |
| Taps cannot skip | with the clock held at Day 30, 15 taps across the screen changed nothing; the button does not exist until the end | `OnboardingInterruptionUITests` |
| Haptics are not replayed | beats are edges of the foreground clock, one at a time; never a catch-up | code; unit tests of the clock |
| Apple Health permission denial | the "Unsupported device" and "Maybe later" paths continue without a system prompt | `AppleHealthOnboardingUITests`, `DeveloperToolsUITests` (pass) |
| Completing onboarding and relaunching | account is created, lands on Today, survives relaunch and sign-out | `AuthOnboardingUITests`, `GoogleSignInUITests` (pass) |
| Relaunch during the ending | the draft resumes at the ending, which restarts from its beginning; it cannot be skipped by relaunching | `OnboardingEndingClockTests.relaunchRestartsEnding` |

### Measured duration

- The **mandatory** part is the ending: 3.4 s flourish plus 13.5 s until "I'm InIt" appears, **16.9 s**
  (`TimelapseTimeline`; asserted by tests: growth 9.9 s). With Reduce Motion: 1.6 s plus 8.0 s,
  **9.6 s**.
- A scripted end-to-end run (account creation to Today, with screenshots and waits) takes about 90 to
  130 s. That is a test's pace, not a person's, and was not measured with a person; typing and
  choosing dominate. I did not time a real first run.

### Things found by looking, and fixed

1. Leaves were on one side (they alternated by array index) and moved when other interests changed:
   now pairs on fixed slots.
2. The scrubber ignored its override (a formatter had re-wrapped the line my edit matched): caught
   because every captured frame was the final scene.
3. XCUITest's slider adjust is too imprecise for exact moments: replaced by a named Jump menu.
4. Pods blended into leaves: lighter pods with outlines and darker peas.
5. The crowd piled into two heaps: now placed without overlap, smaller, spread in depth.
6. At large text the Day counter truncated and the two messages sat over the tree: counter scales to
   one line, messages get a panel at accessibility sizes, overlay type is capped at Accessibility 2.
7. The person's Milo was cropped at the left on tall, narrow phones: the camera is now width-aware;
   a unit test checks four screen sizes at every quarter-step of the sequence.
8. Two UI tests failed on `profile.signOut` ("activation point invalid"). That is a test-helper
   problem in this branch's base: the integration branch already fixes it (`66ac1b1`, `3d0dbf1`).
   With the same helper change applied here both pass.
9. One run took 76 minutes in "wait for app to idle" stalls; rerun alone it takes 90 s. Not
   reproducible, so treated as the machine, not the app.

## Not verified

- **Physical haptics.** Pending a real iPhone. The mapping is `OnboardingHaptics`; whether each beat
  *feels* right is untested.
- **VoiceOver with a screen reader.** Labels, announcements per milestone and the order of elements
  are implemented and the identifiers are exercised by UI tests, but I did not listen to it.
- **Compact iPhone (375×667).** This Xcode has no iPhone SE device type, so no real compact run. The
  camera and Milo placement are unit-tested at 375×667 and three larger sizes; the question screens
  were not run at that size.
- **Dynamic Type on the question screens**, other than the ending and the flourish.
- **Backgrounding during tree growth.** Growth during the questions is driven by answers, not a
  clock, so there is nothing to interrupt; only the flourish and time-lapse were tested.
- **Dark mode for the ending**: its palette is a fixed illustration and the text uses fixed ink on
  it, so it is identical in both modes; it was captured in dark but is by design unchanged.
- **Mandatory answer reactions finishing before navigation.** Not implemented: reactions are
  deliberately non-blocking, as the first brief asked.
- **Onboarding length of a real first-time person** (see above).
