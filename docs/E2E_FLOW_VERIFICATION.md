# End-to-end flow verification (completion criterion)

Second run, 2026-12-02, branch `w11-e2e-shared-circles` (from the release candidate `f0c5f64`), in the real app on one iOS 27.2
simulator ("InIt Flow", iPhone 17) against a REAL local Supabase CLI stack (project `w11flow`, CLI 3.4.0, API/Kong `61321`,
migrations `0001`-`0029`, email confirmations off). Sign-up, sign-in, every RPC and every screen are the app's own. The whole flow is
`App/InItUITests/AccountabilityFlowUITests.swift`. Screenshots are in `/Users/oninactive/dev/accountability-screenshots/rc-flow2/`
(not in the repo): `seg1/` and `seg2/` hold the flow, `tour-light/`, `tour-dark/`, `tour-axxl/` the screen tours, `tutorial-axxl/`
the tutorial overlay at the largest text size.

Since migration 0029 (ADR 0029) circles live on the server: there is **no bridge script** any more. The previous run's bridge
(`scripts/e2e-bridge-circle.sh`) is deleted and was not used.

## Plainly: what is verified and what is not

**Verified in the real app against the real backend (REAL):**
account creation in the app (real GoTrue) and onboarding; Alex creates a circle in the app, chooses Invite only (the form explains that
a private circle has no code and offers a one-tap switch), reads the server-made 10-character code; **Bea, a second account, redeems that
code in the app** and the circle is in her Circles tab; Alex signs back in and **his member list (read from the server) shows Bea** and
the header says 2 members; a Together commitment is created in the app and the invitation reaches Bea on Today and in Circles; she
accepts with "Count it for me" and **her first day arrives in the same app session** (no relaunch); both members' days are contributed by
the production sync path; the server evaluates the circle achievement "A steady week" and Bea (and Alex on a second device) see its
celebration; the member banner is claimed in the app, previewed, worn, taken off, worn again, and Alex sees it on Bea's member sheet;
Bea deletes her account in the app and Alex's circle then says **1 member**, lists only Alex, and shows no unnamed "?" member; a third
account, Cam, who is not a member, cannot see the circle, its commitment or its banner in his Circles tab, Today or Explore, and a wrong
code is refused with the generic message; a **second device** (local data erased with `--reset-local-store`, the server kept) shows the
circle, the commitment and Alex's equipped banner from the server.

**Verified only with the scripted Health stand-in (SCRIPTED-HEALTH):** the step readings. The simulator's Health store is empty, so a
DEBUG-only provider (`UITestDeviceHealthProvider`, installed only with `--ui-test-device-health` plus `INIT_UITEST_HEALTH_DAYS`)
supplies non-sample, device-corroborated `day-yyyy-MM-dd` events. It replaces only the HealthKit read; coordinator, link, outbox,
planner, consent and `record_commitment_contribution` are production code. Real HealthKit is not verified.

**Verified only with a HARNESS step (HARNESS):** `scripts/e2e-time-travel.sh` (moves the commitment and members 12 days back, because
circle achievements need days that began 24 h after creation and 7 steady days; run between the two segments and labelled in its own
output), and the resets of my own stack (`supabase db reset`) and simulator (`simctl erase`, `simctl keychain reset`) between runs.

**Verified only at API level:** `scripts/two-account-api-check.sh` (69 of 69) and `scripts/circles-api-check.sh` (32 of 32) against
this stack, and the 24 SQL files of `supabase/tests` through `scripts/db-test-stack.sh` (24 of 24 PASS), which proves the stack equals
the verified one.

**Not verified / real-device only:** real HealthKit; camera and photos; push; background delivery; two physical phones; the
Release build on a device. The tutorial overlay did not start for a second new account on the same simulator (the "seen" flag is not
per account), so it is captured by `TourAndLeafUITests` (local backend, not the real server).

## Results

Legend: REAL / SCRIPTED-HEALTH / HARNESS. Test names are in `AccountabilityFlowUITests`. Run: seg1 = `test01`-`test05c`, harness,
seg2 = `test06`-`test17`; each executed once in the run that counts.

| Step | What happened | Evidence (test, screenshots) | Result | Kind |
|---|---|---|---|---|
| Alex creates an account, onboards | Real sign-up, goal "Walk 8000 steps a day" proposed as **8,000** (bug c), Health step with Sleep off | `test01`; flow-A01..A06-alex | PASS | REAL |
| Alex creates an Invite-only circle, reads the code | Private hint and one-tap "Use an invite code" asserted, circle created on the server, 10-character code shown | `test02`; flow-B00, B01, B02, B03 | PASS | REAL |
| Bea creates an account | Same onboarding, Health "Maybe later" | `test03` | PASS | REAL |
| Bea redeems the code in the app | "Use a code" on the Circles tab found, dialog explains the code, circle listed, she sees Alex on the member list | `test03b`; flow-C00..C03 | PASS | REAL |
| Alex signs back in, sees Bea | Header "2 members", member row for Bea (server truth) | `test04`; flow-D00, D01 | PASS | REAL |
| Together commitment, invitation | Created in the circle's Activity tab; invitation on Today and in Circles | `test04`, `test05`; flow-D02..D04, E01, E02 | PASS | REAL |
| Accept with "Count it for me", first day at once | Bea's "Kept today" appears without relaunching (bug a) | `test05`; flow-E03..E05 | PASS | REAL + SCRIPTED-HEALTH |
| Member sees the create flow | Together/Side by side open, competition explained as owner/admin | `test05c`; flow-D02b, D02c | PASS | REAL |
| Cam (not a member) | No circle, commitment, invitation or banner anywhere; Explore never lists it; wrong code gives "That invite code doesn't match any circle." | `test05b`; flow-K01..K04 | PASS | REAL |
| Time travel | commitment and members back 12 days | `scripts/e2e-time-travel.sh` | done | HARNESS |
| Automatic contributions | Alex (11,000) and Bea (9,000) a day, 12 days each, "Counted for you", Alex sees his own amount only | `test06`, `test07`, `test08`; flow-F-06..F-08 | PASS | SCRIPTED-HEALTH + REAL sync |
| Circle achievement, celebration, gallery | Server unlocked `circle-steady-week`; Bea saw the celebration once and the Circle section | `test10`; flow-G-bea-* | PASS | REAL |
| Same for Alex on his first device | The unlock and the banner reached him (the banner could be claimed, the gallery lists "A steady week") but the celebration was **not presented on his first device**, so `test09` FAILED on "shown once". It was presented, with the earned-banner line, on his fresh second device. Cause not found (see observations) | `test09` FAIL; flow-G-alex-circle-celebration-1 (second device) | FAIL on first device, PASS on second | REAL |
| Reward claimed and equipped | Banner owned, previewed, worn, taken off, worn again, for both | `test11`, `test12`; flow-H-* | PASS | REAL |
| Other account sees it, persistence | Alex sees Bea's banner on her member sheet; Bea still wears it after a relaunch | `test13`; flow-I-* | PASS | REAL |
| Bea deletes her account | Typed confirmation; Alex's commitment lists no Bea; circle header **1 member**, only Alex listed, no "?" | `test14`; flow-J-* | PASS | REAL |
| Second device | Local data erased, sign in: commitment on Today, circle listed, owner still sees the code, banner shown as worn | `test17`; flow-L01..L04 | PASS | REAL |
| Screens tour | light, dark, accessibility-extra-large | `test15`; tour-light, tour-dark, tour-axxl | PASS (see visual notes) | REAL |
| Health step for a fresh account | Sleep row, scoped Connect; at accessibility-extra-large | `test18` (flow-A04-dee) | captured | REAL |

## Bugs fixed in this branch

| # | Bug (root cause) | Commit |
|---|---|---|
| a | The first contribution waited for the next app open. Accepting, joining, connecting and "count automatically again" now start one detached background sync (`AutomaticCountingSetup.syncSoon`); tests in `GroupSyncAfterChoiceTests` | `5486390` |
| b | The owner's equipped frame or banner was read back but then sanitised against this device's empty inventory, so a second device drew nothing. Server-verifiable items (achievement, circle achievement) are shown and owned when the server holds them; nothing is written from an incomplete inventory. Tests: new device, outage, reconcile (`ProfileRewardsSecondDeviceTests`) | `3f22b6d` |
| c | Onboarding kept the person's words ("Walk 8000 steps a day") as the title and Milo's own 6,000 as the target. An amount in the words with the suggestion's unit is now the target, an amount the plan cannot honour keeps Milo's wording (`GoalSuggestionTypedWordsTests`, `OnboardingTests`) | `6ffb1b1` |
| d | `ProfileCosmeticsRenderTests` flaked under load: renders are pinned (scale, appearance, no animation), the suite is serialized, the baseline is what two consecutive renders agree on; the exact comparison is unchanged | `7a1fd9c` |
| e | A private circle has no code and nothing said so: the editor says it in one line with a one-tap "Use an invite code" | `982e0c9` |
| f | The join dialog still said "6-character code" (server codes are 10) | `ca24908` |
| g | The invite code wrapped mid-code and squeezed Share | `351821b` |
| h | At accessibility text sizes: Circles buttons broke letter by letter, circle section tabs and header actions overlapped, commitment header chips pushed the page past its margins, rows were cut, create-flow chips ran off the screen. Round icon buttons keep their glyph inside the fixed circle | `807ed06` and the commit after it |

## Visual notes (screenshots read)

Read and judged: seg1 B00, B03, A04-alex, C02, D00, D02b, E02, E04, K02, K04; seg2 G-bea, L02; tour-light achievements-circle-section,
today-top, today-group-section, circles-list, commitment-detail, circle-activity, circle-members, frames-and-banners, create-flow-lower;
tour-dark commitment-detail, circle-members, frames-and-banners; tour-axxl circle-members, today-group-section, create-flow,
commitment-detail, frames-and-banners, circle-activity, achievements, circles-list, tutorial health step. Green theme and Chalkboard SE
Bold for Milo only held everywhere; the floating tab bar covered nothing it should not.

Fixed (and re-captured at accessibility-extra-large): Circles buttons, circle tabs, commitment header, create-flow chips (items in the bug
table). **Left open:** at accessibility-extra-large the Achievements gallery content runs past the left margin and tile names are cut;
Milo's speech bubble covers Milo on the Health step; the circle header's round chat/settings icons were squeezed before the last fix and
were not re-captured; the commitment screen shows "Counted for today" next to "Count it for me" on a fresh device.

## Observations (not fixed)

- Alex's first device did not present the circle celebration (above); his second device did.
- A fresh device shows a recent circle celebration again (its "seen" list is device-local), and personal goals are device-local, so
  the second device has no personal goal.
- After a member leaves, the circle's weekly shared target (112,000) keeps its two-member size.
- The tutorial overlay's "seen" flag is device-wide, not per account.
- Load from other sessions caused one full run to fail for infrastructure reasons (taps timing out); the counted run is the clean one.

## Commands and counts

`scripts/db-test-stack.sh supabase_db_w11flow`: 24 of 24 PASS. `scripts/two-account-api-check.sh`: 69 of 69. `scripts/circles-api-check.sh`:
32 of 32. UI runs by `xcodebuild test-without-building` with `TEST_RUNNER_INIT_E2E_FLOW=1`, one segment per invocation.
`make lint`: 0/579 files require formatting. `make package-test`: every target passed (Swift Testing runs of 45, 41, 366 (InItFeatures),
78, 640 (InItCore), 11 and 17 tests). `swift test --parallel` twice more after the last change: all green, including the render suite.
Release check: `swift build -c release --product InItComposition` succeeds and `nm` finds 0 `UITestDeviceHealthProvider` symbols in the
Release object. APIs re-run at the end: 69 of 69 and 32 of 32.
**Not captured:** the tutorial overlay at accessibility-extra-large (a `TourAndLeafUITests` run at that size did not finish in ten
minutes and was stopped), and the iPhone SE run and the large (non-accessibility) text size run were skipped by the owner's scope change.

## Reproduce

`supabase init` in a scratch dir, `project_id` `w11flow`, ports 613xx, copy `supabase/migrations/*.sql`, `supabase start -x
studio,imgproxy,edge-runtime,logflare,vector,mailpit,postgres-meta`; write the gitignored `Config/Secrets.Development.xcconfig` (local URL
and publishable key, `SUPABASE_PROFILE_SYNC = YES`, `SUPABASE_FRIENDS_SYNC = YES`) and delete it afterwards; run `test01`-`test05c`
with `TEST_RUNNER_INIT_E2E_FLOW=1`, then `scripts/e2e-time-travel.sh <dir> <commitment-id> 12`, then `test06`-`test17`.
