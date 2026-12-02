# End-to-end flow verification (completion criterion)

Run 2026-12-02 on branch `w9-e2e-flow` (from the release candidate `ceefc33`), in the real app on one iOS 27.2 simulator
("InIt Flow", iPhone 17) against a REAL local Supabase CLI stack (project `w9flow`, CLI 3.4.0, API/Kong `58101`, migrations
`0001`-`0027` plus the new `0028`, email confirmations off). Sign-up, sign-in, every RPC and every screen are the app's own. The
whole flow is `App/InItUITests/AccountabilityFlowUITests.swift`; screenshots are in
`/Users/oninactive/dev/accountability-screenshots/rc-flow/` (not in the repo; failure and diagnostic frames are in `debug/`,
the iPhone SE run in `se/`).

## Plainly: what is verified and what is not

**Verified in the real app against the real backend (REAL):** an account is created in the app with real GoTrue, onboarding
(including the Health step with the optional Sleep row left off) is completed, a circle is created in the app and its invite
code is redeemed by a second account in the app, a Together commitment is created through the new creation flow, the invitation
reaches the second account on Today and in the Circles tab, it is accepted with automatic counting, both members' days are
contributed by the production sync path, the server evaluates the circle achievement "A steady week" and both members see its
celebration once and find it in the gallery's Circle section, the member banner is claimed in the app, shown as owned, previewed,
equipped, unequipped, equipped again, survives a relaunch, and the other member sees it on the member sheet. Deleting an account
in the app (typed confirmation) leaves the commitment consistent for the other member.

**Verified only with the scripted Health stand-in (SCRIPTED-HEALTH):** the step readings. The simulator's Health store is empty
and sample readings are never sent to groups, so a DEBUG-only provider (`UITestDeviceHealthProvider`, installed only with
`--ui-test-device-health` plus `INIT_UITEST_HEALTH_DAYS`) supplies non-sample, device-corroborated `day-yyyy-MM-dd` events. It
replaces ONLY the HealthKit read; the coordinator, store, link, outbox, planner, consent and `record_commitment_contribution`
are production code. **Real HealthKit remains unverified** until `docs/DEVICE_TEST_CHECKLIST.md` is run on a device.

> **Update 2026-12-02 (migration 0029, ADR 0029): the circle bridge is obsolete.** Circles are no longer device-local when the
> backend is configured: the app creates the circle on the server (`SupabaseCircleRepository`), the owner's code comes from
> `circle_invites`, and a second account redeems it through `redeem_circle_invite` and appears in the members list with her
> profile. `scripts/e2e-bridge-circle.sh` was deleted; steps below that mention it describe the run as it was, before 0029. A
> fresh app run needs no bridge, but choose **Invite only** (or Open) when creating the circle, because the default (private) accepts no code. The
> two-account lifecycle is verified at the API level by `scripts/circles-api-check.sh` (docs/TWO_ACCOUNT_VERIFICATION.md);
> the in-app two-phone run has NOT been repeated by this change (no simulators were used).

**Verified only with a HARNESS step (HARNESS):** (1) (obsolete, see above) `scripts/e2e-bridge-circle.sh` mirrored the device-local circle onto the
local server, because circles are device-local in the app (`LocalCircleRepository`; there is no Supabase circle repository, see
`docs/CIRCLE_IDENTITY_INTEGRATION.md`). Without it a commitment cannot be created in a circle. This is a missing product
integration, not a test convenience: **"joins a circle with a friend" is only verified on one device (same local store), not
across two phones.** (2) `scripts/e2e-time-travel.sh` moves the commitment and members back 12 days, because the circle rules
need days that began 24 h after creation and 7 steady days. (3) Re-run resets on my own stack and simulator (below).

**Real-device only / not verified:** real HealthKit; two physical phones sharing one circle (needs a server circle repository);
Release-build behaviour on a device; push; the Cam/non-member negative check was NOT run in the app (a stranger cannot open the
member sheet of a circle they are not in, and the server rule is covered by `supabase/tests/profile_cosmetics.sql`,
`circle_member_rewards.sql`, which pass on this stack).

## Results

Legend: REAL / SCRIPTED-HEALTH / HARNESS. Test names are in `AccountabilityFlowUITests`.

| Step | What the app did | Evidence (test, screenshots) | Result | Kind |
|---|---|---|---|---|
| A Alex creates an account, onboards | Real GoTrue sign-up, name, username (checked on the server), interests, first goal, Health step lists only "Daily steps", Sleep row offered and OFF (asserted), "Connect" scoped to steps | `test01`; flow-A01..A06-alex-* | PASS | REAL (+ scripted Health permission) |
| A' Bea: same, "Maybe later" on Health | Same screens, Health skipped | `test03_AlexSignsOutAndBeaCreatesAnAccount`; flow-A*-bea-* | PASS | REAL |
| B Alex creates a circle, gets the code | Circle created (invite only), celebration, personal "Day One Crew" celebration, 6-character code shown to the owner | `test02`; flow-B01..B03 | PASS | REAL (circle is local) |
| C Bea joins with the code | Code redeemed in the app, circle in Bea's list | `test03b_BeaJoinsWithTheCode`; flow-C01, C02 | PASS (one device, local store) | REAL / local |
| Bridge | server `circles` + `circle_members` rows for the same id | `scripts/e2e-bridge-circle.sh` (prints `HARNESS:`) | done | HARNESS |
| D Alex creates a Together commitment | New creation flow from the circle's Activity tab, steps, "By itself", shares amounts; created on the real server | `test04`; flow-D01..D04 | PASS | REAL |
| E Bea sees and accepts the invitation | Card on Today and in the Circles tab (scoped, once, not also as a legacy challenge after fix 1), accepted with "Count it for me" on, completion only | `test05`; flow-E01..E04 | PASS | REAL |
| Time travel | commitment, members and circle membership moved 12 days back | `scripts/e2e-time-travel.sh` (prints `HARNESS:`) | done | HARNESS |
| F Contributions arrive | Alex (11 000 steps a day) and Bea (9 000): `commitment_contributions` 12 days each (132 000 / 108 000), "Counted for you", no hand check-in, kept days shown for both; Alex sees his own amount only, Bea's is completion only | `test06`, `test07`, `test08`; flow-F-06/07/08 | PASS | SCRIPTED-HEALTH + REAL sync |
| G Circle achievement, celebration, gallery | Server unlocked `circle-steady-week` (evidence `{days:7, members:2}`); Alex and Bea each saw the celebration once (not again after a relaunch), with "You took part, so you earned Steady week banner", Circle section in the gallery | `test09`, `test10`; flow-G-*; Circle activity strip in debug/diag-2 | PASS (steady week; "First one together" needs a completed target and was not part of this run) | REAL (after the HARNESS days) |
| H Rewards | Banner claimed in the app, owned + "New" + "Others can see this one", preview, wear, take off, wear again, for both | `test11`, `test12`; flow-H-* | PASS | REAL |
| I Other account sees it; persistence | Alex's member sheet for Bea shows her banner; Bea relaunches and still wears it | `test13`; flow-I-* | PASS | REAL |
| I' Non-member does not see it | not run in the app | (server SQL tests only) | NOT RUN in app | - |
| J Account deletion | Typed confirmation, back on the welcome screen; Alex's commitment lists only Alex. The circle roster still says "2 members" (local circle, shows "?"): a consequence of circles being device-local | `test14`; flow-J-* | PASS for the commitment, PARTIAL for the circle roster | REAL |
| Screens tour | light and dark (simulator appearance), plus iPhone SE | `test15`, `test16`; tour-*, se/tour-* | PASS | REAL |

Re-run resets (HARNESS, my own stack and simulator only): after an earlier run that mixed accounts, `commitment_contributions`,
`circle_achievements`, `circle_evaluation_runs` and the two `cosmetic_inventory` rows were deleted on the stack and the celebration
"seen" file and the banner grant were removed from the app container, so the achievement could be unlocked, celebrated and claimed
again from a clean state. The final G/H/I/J results above are from the clean re-run.

## Bugs found and fixed

| # | Bug (root cause) | Commit |
|---|---|---|
| 1 | Every commitment invitation was drawn twice on Today: `list_group_challenges` (0012) returned commitments too, so the legacy "Challenge invitation" card (different semantics) appeared next to the real one. Migration `0028` limits the legacy list to `start_day is null`; `supabase/tests/legacy_challenge_list.sql` | `3355947` |
| 2 | A bare `accessibilityIdentifier` on a container replaced every child's identifier (invitation Join, Today rows, the commitment screen controls), so they could not be addressed by tests or accessibility tooling. Containers now contain their children | `7c5384c` |
| 3 | Sign-out drops the device-only counting choice by design, and "Count it myself" was one way: a person who chose "By itself" could never return to it. The check-in card now offers "Count it for me" (`GroupCommitmentFeatureTests`: countAutomaticallyAgain) | `cecbc94` |
| 4 | The circle celebration omitted "You took part, so you earned ..." when the grant was made in an earlier pass (the app was closed before the celebration was shown). `ownedCircleMemberRewards` (test in `VerifiedProfileRewardTests`; `VerifiedProfileRewardFeatureTests` updated) | `adefef4` |
| 5 | Frames & banners: choosing a row far down left the preview and Wear it/Take it off scrolled out of view; the sheet now scrolls back. Circles tab progress line cut off mid-sentence after one line; now two | `a4490ae` |

## Observations (not fixed)

- Circles are device-local: no in-app server circle, so the criterion cannot pass across two phones (the HARNESS bridge).
- After a fresh sign-in the first contribution sync happens on the next app open, not immediately after "Count it for me"
  (the test relaunches the app, as a person coming back would).
- Account deletion does not update the device-local circle roster ("2 members", an unnamed "?" member) although the server and the
  commitment are consistent.
- A second device's own Frames & banners preview shows no banner for an account that equipped one on another device (SE run):
  equipped state is not read back from the server for the owner.
- Today's personal goal says "Walk 8000 steps a day" but Milo's proposed commitment shows "0 / 6,000 steps".
- `-AppleInterfaceStyle Dark` as a launch argument is not honoured by the app; dark mode was captured with `simctl ui appearance dark`.
- Cold simulator launches can sit on the splash for 40 s or more under load, and a simulator keychain survives an app uninstall
  (a stale session shows up after resetting the stack); `xcrun simctl keychain <udid> reset` is part of the reset procedure.

## Commands and counts

`make lint`: 0/554 files require formatting. `make package-test`: every target passed (Swift Testing runs of 23, 36, 328 (InItFeatures),
78, 617 (InItCore), 10 and 8 tests, plus targets without tests). `scripts/db-test-stack.sh supabase_db_w9flow`: 21 of 21 SQL files PASS on
`0001`-`0027`, and `legacy_challenge_list.sql` PASS with `0028`. Release check: `swift build -c release --product InItComposition` succeeds;
`nm` over the Release objects finds no `UITestDeviceHealthProvider` symbol (the one object file is empty, 0 symbols), while the Debug
objects contain 661 symbol lines; the only reference is inside `#if DEBUG` in `AppContainer.makeTracking`. XCUITest runs: final green runs
were `test01`,`test02` (1 run), `test03`,`test03b`, `test04`, `test05`, `test06`-`test08`, `test09`-`test10`, `test11`-`test13`, `test14`,
`test15`-`test16`, each executed 1, failed 0 in the run that counts; the earlier failed runs are the bugs above and infrastructure flakes
(a runner "crashed with signal kill before establishing connection", slow cold launches).

## Reproduce

`supabase init` in a scratch dir, `project_id` `w9flow`, ports 581xx, studio/mail/analytics/edge off, copy `supabase/migrations/*.sql`,
`supabase start -x studio,imgproxy,edge-runtime,logflare,vector,mailpit,postgres-meta`; write the gitignored
`Config/Secrets.Development.xcconfig` (local URL and publishable key, `SUPABASE_PROFILE_SYNC = YES`, `SUPABASE_FRIENDS_SYNC = YES`);
run the steps in order with `TEST_RUNNER_INIT_E2E_FLOW=1` (no circle bridge since 0029) and running
`scripts/e2e-time-travel.sh <dir> <commitment-id> 12` after `test05` (`TEST_RUNNER_INIT_E2E_DAYS=12`).
