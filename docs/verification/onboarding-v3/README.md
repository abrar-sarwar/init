# Onboarding V3: what was built, what was checked, what was not

Branch `feature/onboarding-redesign`, worktree `~/dev/init-onboarding`. Nothing pushed or merged in
this round. Commits (oldest first): `adc98b3`, `c5cad25`, `ed795a6`, `97ba38c`, `f078c83`, `c11af7e`, `b86df3a`.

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

## Not done

- **Phase 7, the interactive walkthrough** (tutorial coordinator, spotlights over the real tabs, Milo
  moving between controls, replay from settings). Not started: it needs a coordinator wired into
  the real tab hierarchy and anchors on controls in five screens, which I could not do properly in
  the remaining effort. Nothing in the app pretends to be it.
- **Phase 8, The First Leaf**: not built. The groundwork exists (`AchievementRepository.grant` and
  `record` are idempotent, `CosmeticItem` supports `.achievement` unlocks), but a head-leaf
  slot, a field on `MiloAppearance` that older profiles decode as "leaf shown", a grandfathering rule
  so existing users keep their leaf, the renderer rule, the reveal and the equip flow are not
  written. Milo still has his leaf from the first screen.
- **Phase 9 (tutorial and reward progress in the draft)**: the draft now keeps commitments
  (`goalIDs`) and still keeps name, handle, interests, Health answered and scene. Tutorial and reward
  state do not exist because those phases do not.
- **Phase 6 detail**: the Day-365 time-lapse still draws only the interests' leaves and its own pods;
  it does not draw one pea per chosen commitment. The garden flourish before it does.

## Implemented but not verified

- **Phone sign-in against a real provider.** No SMS provider is configured anywhere I can reach, so no
  code was sent or verified. Delivery, code length/expiry on the project, the real Supabase error
  strings (the app reads the error text to pick a message) and returning-user login are unverified.
  See `docs/PHONE_AUTH_SETUP.md` for the exact configuration. No database migration is needed.
- **Linking** a phone to an existing email/Google account is not implemented, on purpose (see that
  document). A person who signed up by email and later signs in by phone gets a new account.
- **Health permission scoping.** The Health request still asks for the same set of reads as before;
  it is not narrowed to only the matched commitments. Only the *attachment* to goals is per
  commitment.
- **Instruments.** Performance was measured by timing the same Canvas on the CPU (`ImageRenderer`)
  in tests; I did not run an Instruments Time Profiler trace on a device or simulator.
- **Physical-device behaviour** (haptics, real SMS, real HealthKit) as before.
- **Small-screen layouts** for the new commitments screen were not run on a compact device (no SE
  device type is installed here).

## Required Supabase configuration and migrations

- **Phone sign-in:** enable the Phone provider and an SMS provider, six-digit OTP, set rate limits,
  consider CAPTCHA, optionally test numbers. Exact steps: `docs/PHONE_AUTH_SETUP.md`.
- **Migrations:** none. Commitments are ordinary goals; archiving uses the existing `isArchived`.
