# Onboarding V3: what was built, what was checked, what was not

Branch `feature/onboarding-redesign`, worktree `~/dev/init-onboarding`. Nothing pushed or merged in
this round. Commits (oldest first): `adc98b3`, `c5cad25`, `ed795a6`, `97ba38c`, `f078c83`, `c11af7e`, `b86df3a`, then `c3cf213`
(tour + First Leaf), `ae3b93b`, `35c779a` (scoped Health, time-lapse peas), `81ee7cc` (wellness), `7522ae5`
(tour layer fixes, UI tests, frame probe). **The stable commit for integration is `7522ae5`** (plus a final
docs-only commit recording the verification below).

## Done, with the evidence for each

| Phase | What exists | Evidence |
|---|---|---|
| 2 Interests | Finance, Programming, Recovery, Careers and Technology are no longer offered on the onboarding interest screen; Cooking & hobbies is "Cooking". They stay in `GoalCategory`, so existing goals, profiles and the profile editor, circles and Explore are untouched; a draft drops them. Wellness gains vape-free, smoke-free, nicotine-free, alcohol break, drink less, cut back on screen time, healthier routine | `OnboardingTaxonomyTests` (retired not offered, still decode, wellness wording); `adc98b3` |
| 1 Name and username | Separate screens (`.name`, `.username`). Name: Milo greets by name. Username: live availability, invalid/taken/unverifiable handled. No photo or biography asked. Draft resume asks for whichever is missing | updated `OnboardingTests`, `GoalSuggestionTests` (resume), UI helpers; `c5cad25` |
| 5 Habit education | New scene before the ending with the supplied copy, no promise of a shorter time | `OnboardingTests` (flow), UI helpers; `ed795a6` |
| 5 365-day journey and performance | The time-lapse is Day 1, 7, 30, 60, 100, 200, 365. Crowd bounded to 60 (was 360); drawn at 30 fps. Per-frame cost at 3x, CPU path: **8.6 ms to 2.9 ms** at the last milestone; crowd placement 0.3 ms | `LifetimePerformanceTests` (prints with `INIT_PERF=1`), `TimelapseTimelineTests`; `ed795a6` |
| 3 Commitments | Up to eight per onboarding. Ideas from the interests, custom words, adjustable amount and days, tap to change, button to take back. Every commitment is a real goal with a stable id (first keeps the old id); the same commitment twice is one goal; removal archives; the draft keeps `goalIDs`; resume finds the same goals. Each commitment is one pea, hanging on a stalk beside the leaf of its own interest at a fixed spot (eight non-overlapping spots per leaf), bouncing in once | `OnboardingTests.multipleCommitments`, `commitmentCap`, edit/changeGoal test, `render/garden-story.png`; `97ba38c` |
| 4 Apple Health | Milo rests in the watering pose beside the tree; a stream falls to the roots; the plant stirs; still under Reduce Motion. Health is matched to every commitment it can measure (private ones only); the rest stay manual | `OnboardingTests.healthMatchesEachCommitment`, `render/watering.png`; `c11af7e` |
| 1 Phone sign-in | E.164 parsing with 47 countries, Supabase OTP implementation, resend countdown, local rate limits, invalid/expired/too-many handling, persistent session through the SDK, screen in the auth flow | `PhoneNumberTests`, `PhoneSignInTests`; `docs/PHONE_AUTH_SETUP.md`; `f078c83` |
| Sequential growth | One leaf per interest, alternating: the first on the left, the second on the right and slightly higher, and so on up the stem. Each branchlet extends before its leaf unfurls; leaves always point up and out. A deselected interest frees its slot, which the next pick reuses, and no other leaf moves. Peas hang beside their own interest's leaf, never overlapping; removing a commitment removes only its pea; a commitment whose interest wasn't picked hangs by the first leaf | `GardenSlotTests` (alternation, rising height, orientation, pea spots at least 9 apart), `OnboardingTests.leavesAlternate` and `multipleCommitments`, `render/garden-story.png`, real-app frames `sim-light/48-*`, `51c-*`; `b86df3a` |
| 6 Celebration | "Look what we've grown" is preserved; it lists every commitment and shows every leaf and the pea pod | `OnboardingScenes.ReadyScene`; garden renders |

## Verification on the final commit

- Package tests (all suites) and lint: clean.
- **11 UI tests pass on `b86df3a`**: the full showcase walkthrough (welcome, name, username, interests,
  two commitments, Apple Health, circles, friends, habit, ending, Today), sign-up and relaunch,
  Apple Health "maybe later" and unsupported-device paths, Developer Tools replay, Google sign-in.
- Reduce Motion: pea bounce, leaf unfurl and the water stream have still variants; the time-lapse
  has its own shorter sequence (`TimelapseTimeline(reduceMotion:)`). Checked in code and in earlier
  real-app captures of the time-lapse; I did not capture the new peas or the watering under Reduce
  Motion in the simulator.
- Maximum selection: commitments are capped at eight (`commitmentCap` test); interests are not capped
  (seventeen leaves render without clipping, `render/garden-story.png`).
- Backward navigation: interests, commitments and their pea places are held in the view model and the
  draft; `multipleCommitments` and the resume checks cover going back and returning.

## Finish round: what was added after `b86df3a`

| Area | What exists | Evidence |
|---|---|---|
| Interactive walkthrough | Centralised `TutorialCoordinator` over the real tabs: Today, create goal (real editor, non-interactive, nothing saved), Explore, Circles, Find friends (real `FriendsView`, username search highlighted), Profile (Edit Profile), Milo. Spotlight cut-outs, Milo moves between targets, bubbles avoid the tab bar, pause, tap to advance, skip, replay from Profile, resume after interruption, foreground-only clock, Reduce Motion | `TutorialCoordinatorTests`; `TourAndLeafUITests` (3 pass: tour + reveal + equip + relaunch + replay; skip; tap-advance), frames `compact/tour-*`, `sim-tour/tour-*` |
| The First Leaf | Separate `headLeaf` cosmetic slot; new Milo has no leaf until earned; reward, achievement and wardrobe item (stable ids `first-leaf` / `firstLeaf`); reveal with Equip Leaf; unlocks once; legacy profiles decode as "leaf shown" (existing users keep it); skipping the tour still leaves it claimable | `FirstLeafTests`, `FirstLeafSessionTests`, `CosmeticsTests`, `PodRosterTests`; `leaf-1-reveal.png`, `leaf-2-equipping.png`, `leaf-3-today.png` |
| Day-365 time-lapse | Every commitment is a pea | `TimelapseTimelineTests`, `render/timelapse.png` |
| Apple Health scope | Only the HealthKit types the matched commitments use are requested; a step with nothing measurable says so and has nothing to connect | `OnboardingTests.healthMatchesEachCommitment`, scoped-request tests, `AppleHealthOnboardingUITests`, `DeveloperToolsUITests` |
| Wellness limits | Alcohol "drink less" is a weekly count of alcohol-free days. Real ceilings need a new goal model: documented, not built | `docs/WELLNESS_LIMIT_GOALS.md` |

## Verification

- **Package tests:** 503 tests pass (`swift test`); `make lint` clean (swiftlint not installed here).
- **UI tests, standard simulator (iPhone 17, "InIt V3 Standard"):** tour/leaf (3), Apple Health (2),
  Developer Tools replay (2), showcase walkthrough, ending frame probe: pass.
- **UI tests, compact simulator (iPhone SE 3rd gen, 375x667, "InIt V3 Compact"):** showcase walkthrough,
  welcome entrance, full tour + reveal + equip, ending frame probe: pass. Frames in `compact/`.
- **Reduce Motion (system setting on the simulator):** showcase walkthrough and the full tour/reveal pass.
  Frames in `reduce-motion/`.
- **Phone sign-in:** still externally unverified (no SMS provider). Do not treat it as working.

### Found by looking and not yet fixed

- On the compact screen the tour's pause and Skip controls sit over the app's own header (Explore title,
  chat button). Taps still work; it looks crowded. To be reworked in V4.
- The commitments list is cramped under the plant on 375x667 and scrolls behind Continue.

### Performance (simulator, Mac CPU; not a device)

| Measure | Result |
|---|---|
| CPU drawing benchmark (`LifetimePerformanceTests`, `INIT_PERF=1`) | per-frame cost at the last milestone 8.6 ms to 2.9 ms; crowd placement 0.3 ms. This is a CPU `ImageRenderer` cost, **not** a frame rate |
| Runtime frame pacing of the Day-365 time-lapse (`EndingPerformanceUITests`, debug probe) | standard sim: median 33.3 ms (the 30 fps budget), p95 66.7 ms, max 100 ms, **28% late frames**. Compact sim: median 33.3, p95 100, max 200, 29% late. XCUITest polling runs alongside, so this is a pessimistic simulator number, but the late-frame rate is real work for V4 |
| Time Profiler (`instruments/time-profile-summary.txt`, trace in `instruments/`) | 8,441 samples over 25 s of the ending. Top app frames: `TreeArtist.drawHero`, `MiloFigure ==` and `MiloFigure.body` (SwiftUI diffing the character), `fillLeaf`, `LifetimeRenderer.drawSprite` |
| Animation Hitches template | **Not supported on the simulator**; needs a physical device |

Physical-device frame rate, haptics, real HealthKit and real SMS were not measured.

### Recording

`recording/onboarding-v3-full.mp4`: showcase (welcome through ending to Today) then tour, reveal and equip,
real app on the standard simulator, one continuous capture. Local only (git-ignored, large).

## Remaining blockers

- Phone sign-in needs a configured SMS provider (`docs/PHONE_AUTH_SETUP.md`).
- Physical-device haptics, VoiceOver listening pass, device frame rate.
- Real ceilings for wellness limits (`docs/WELLNESS_LIMIT_GOALS.md`).

## Required Supabase configuration and migrations

- **Phone sign-in:** enable the Phone provider and an SMS provider, six-digit OTP, set rate limits,
  consider CAPTCHA, optionally test numbers. Exact steps: `docs/PHONE_AUTH_SETUP.md`.
- **Migrations:** none. Commitments are ordinary goals; archiving uses the existing `isArchived`.
