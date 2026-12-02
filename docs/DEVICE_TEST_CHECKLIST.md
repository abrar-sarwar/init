# Real-device test checklist

Run on the owner's iPhone with a **Release-Development** install (`docs/DEVICE_INSTALL.md`). Every row is a thing a
simulator cannot prove or has not proven. Nothing here has been run on hardware; the last column is for the owner.
Mark `P` pass, `F` fail, `N/A` not applicable to this build, with a note.

Conventions: "Account A" and "Account B" are two separate accounts on two phones (or one phone and a second
simulator/device). "Health app" is the system Health app. Rows tagged **(if present)** depend on features that may
not be in the installed commit: check the Profile, Today and Circles screens first and mark N/A honestly.

## 1. Launch, onboarding, identity

| Area | Steps | Expected result | Why the simulator cannot prove it | Pass/fail/notes |
|---|---|---|---|---|
| First launch | Install, trust the developer profile, open InIt Dev. | App launches to the welcome screen with no crash and no "can't start" screen (that screen means empty Supabase URL/key in Release). | The simulator never exercises code signing, the on-device main-thread stack (1 MB; Debug overflowed on a phone) or Release optimisation on arm64 hardware. | |
| Onboarding | Complete the flow: welcome, sign-in, interests, first goal, Connect Apple Health, shared pod, participation, ready. Force-quit midway and relaunch. | Resumes where it left off. Apple Health step appears once, "Maybe later" continues. | Real Health sheet and a real kill/relaunch cycle (draft persistence in the app container). | |
| Sign up with email | Create account with a fresh email. If "Confirm email" is on in Supabase, open the link from a mail client, return and sign in. | Account created; with confirmation on, message "Check your email to confirm your account, then sign in." appears first. Sign-in works afterwards. Profile loads (needs `SUPABASE_PROFILE_SYNC = YES` and migration 0005). | Real network, TLS, real Keychain session storage. The confirmation link has no in-app handler, so a mail client round trip is the only way to test it. | |
| Sign in / out with email | Sign out, sign in with the same account; wrong password. | Sign-in succeeds; wrong password shows a plain error. After sign-out, Health and location data is wiped from the device (SECURITY.md). | Keychain persistence across launches differs on device. | |
| Phone SMS sign-in | Look for a phone sign-in option. | **Expected N/A:** no phone/OTP flow exists in this build (a phone number is used only for opt-in contact discovery). If an option exists, mark F and note it. | Needs a real SIM and SMS provider; moot here. | |
| Google | Tap Continue with Google (needs real client ids, section 8 of the install guide). Complete the sheet; also cancel it once. | Signed in; account links to an existing email account with the same verified email rather than duplicating. Cancel returns quietly. With empty client id: "isn't set up for this build yet". | The real Google sheet and URL-scheme return were never run in UI tests (ADR 0009). | |
| Sign in with Apple | Look for an Apple button. | **Expected N/A:** not built. Mark F only if a button appears without working. | Entitlement and real Apple ID. | |
| Account deletion | Profile > delete account. | On a **local-only** account the local data is wiped. With a Supabase backend: **expected "Account deletion is handled by the server and is not available yet"**; the Auth user remains. Record exactly what the UI says. | Server deletion is not implemented, so only hardware plus a real backend shows what the user sees. Local wipe of files in the real app container also needs a device. | |

## 2. Apple Health (read-only)

Prepare: a phone with real Health data; ideally an Apple Watch for rings, stand, sleep, HRV, VO2 max. Disconnecting in
InIt never revokes the system permission; only Settings > Health > Data Access & Devices > InIt does.

| Area | Steps | Expected result | Why the simulator cannot prove it | Pass/fail/notes |
|---|---|---|---|---|
| Permission sheet content | Make a goal using Steps (or Connect Apple Health in onboarding). | System sheet lists **only** the requested types: onboarding asks four (steps, walking/running distance, workouts, sleep). Nothing writable ("Turn on all" shows read access only; InIt requests no share types). | The simulator Health store is empty and its sheet is not a faithful stand-in. `HealthAuthorizationTests` compare type sets only. | |
| Steps | Compare InIt's day total to Health's total for today and yesterday. | Equal (Health's de-duplicated total across phone and watch). | Needs real samples from multiple sources. | |
| Walking/running distance | Walk or run; compare. | Matches Health in metres/km per the goal's unit. | Same. | |
| Cycling and swimming distance, flights climbed, active energy, exercise minutes | Create a goal for each (where the registry offers it); compare with Health/Fitness. | Matches within rounding. No zero entry when there is no data. | Never run against real records (TRACKING.md items 9-11). | |
| Workouts | Record two workouts, sync, record a third, sync. Also try a workout of a specific kind (run, cycle). | Exactly one new entry per new workout; per-kind goals count only that kind. | Anchored query on real HealthKit anchors. | |
| Sleep | Use a night recorded by phone and watch. | No double counting; the night is attributed to the right calendar day. | Needs overlapping real sources. | |
| Mindful minutes, stand hours | Log a Mindfulness session (Health or another app); wear the watch for a day. | Mindful minutes and stand-hour counts match Health/Fitness. | Real category samples. | |
| Activity rings | Compare Move, Exercise, Stand and "rings closed" with the Fitness app for a closed and an open day. | Match; a day with no summary shows nothing (never three empty rings). | `HKActivitySummaryQuery` has never run on real data (TRACKING.md item 10). | |
| Resting HR, HRV, VO2 max | Settings: Personal insights, switch one on at a time. | System sheet lists only that type. Insights appear only after about a week of readings plus a week of baseline; private to the person, no sharing. | Needs weeks of watch data; sheet fidelity. | |
| Nutrition | Add dietary records in another app (e.g. food log). In InIt Nutrition, read the explanation, allow, import a day; repeat the import. A water-only target requests only dietary water. | Sheet lists only the five dietary types (or only the measure asked); totals match Health; second import adds nothing; imported items are read-only. | `HealthKitNutrition` has never read a real record (TRACKING.md item 9). | |
| Body measurements | If the screen offers body mass/height, connect. | Sheet lists only body mass and height; no write. | Real samples. | |
| Late watch sync revising a day | Walk with the phone off the watch or with the watch disconnected; let the watch sync later; reopen InIt. | The earlier day's total is **revised** (rewritten), not duplicated; no zero entries. | Real delayed sync from a watch (two-day overlap logic only unit-tested). | |
| Deny | Decline in the sheet. | No entries, no zeros, manual check-in still works; a clear message and a link to Settings. No repeated prompt. | The simulator sheet and the post-denial state differ on device. | |
| Revoke in Settings | Settings > Health > Data Access & Devices > InIt, turn all off; reopen InIt. | No new entries, history untouched, no zeros, goal falls back to manual check-ins with an honest message. | Only Settings on a device does it. | |
| Disconnect in InIt | Tracking settings: Disconnect a source. | InIt stops reading it; permission is NOT revoked (stated in the UI); history stays. | Same. | |
| Observer behaviour (foreground only) | With InIt open and in the foreground, add a workout in Health. Then background InIt, add another, wait a few minutes, reopen. | Foreground: appears without manual sync. **No promise of instant background updates:** background delivery is not enabled, so nothing arrives while the app is closed; the second workout appears on the **next foreground**. A failure is only "never appears after reopening". | The observer needs the real Health daemon; background behaviour needs real app suspension. | |
| Deleted workouts | Delete a workout in Health, reopen. | **Known limitation:** the entry is **not** removed (deletions are not applied yet). Record what happens. | Real anchor deletions. | |
| Gym visits (location) | Save a gym place; stay 20+ minutes with the app open; repeat with a recorded workout during the stay. | One "Attendance detected" entry; with a workout it reads "Device-corroborated". Only "While Using" is requested; visits with the app closed are **not** detected by design. | Region events cannot be driven from a test on the simulator. | |

## 3. Group commitments with real Health data (two accounts)

Needs migration 0016+ applied and Account A and B in a shared circle. Reachability of the group commitment screens depends
on the entry points in ADR 0017; if a screen is not reachable in the installed build, mark N/A.

| Area | Steps | Expected result | Why the simulator cannot prove it | Pass/fail/notes |
|---|---|---|---|---|
| Contribution appears | A and B join a "together" commitment on Steps with sharing consent on. Walk on both phones; open the commitment on the other phone. | The group total shows both contributions; each contribution carries the day, not the minute; raw Health samples never leave the phone. | Real Health on two physical devices and a live backend (never exercised over HTTP). | |
| Revision | Let a delayed watch sync change a day on A. | B's view shows A's revised amount, not a duplicate. | Late sync timing. | |
| Consent withheld | B has consent off for the commitment (`sharesProgress`). | B's amounts are not shared and not counted; B is not framed as having failed or being dishonest. | Needs the real two-account contribution path. | |
| Small groups | Run with fewer than three contributors. | The group total is withheld (only "target reached" is answered) while fewer than three have contributed (SECURITY.md). | Server behaviour with real accounts. | |
| Rankability | Try a competitive commitment on sleep or weight wording. | Refused (client and server). Personal-only sources never ranked. | Server round trip. | |
| Leaving | B leaves the circle or commitment. | B's contributions stop counting going forward as designed; B's private data stays on B's phone; A sees no personal information. | Two live accounts. | |
| Blocked | A blocks B (if testing blocks). | Neither sees the other in pods, lists or totals. | Two live accounts. | |

## 4. Camera, photos, circle pictures

| Area | Steps | Expected result | Why the simulator cannot prove it | Pass/fail/notes |
|---|---|---|---|---|
| Camera permission string | Circle picture editor: Take a photo (front camera). | Prompt reads: "InIt uses the camera only when you choose to take a photo for a circle picture. Nothing is recorded or uploaded until you confirm the photo." App does not crash. (Before this string existed iOS would terminate the app here.) | The simulator has no camera (`isSourceTypeAvailable(.camera)` is false), so this path was never run. | |
| Camera denied | Deny, then try again. | Plain message; library choice still works. | Same. | |
| Photo picker | Choose from the library. | System picker (no library permission prompt for `PhotosPicker`); crop and preview work. | Real photo library and Live Photos/HEIC. | |
| EXIF / GPS stripped | Pick a geotagged photo, save the circle picture, then export the stored file (or inspect it on a Mac, `mdls`/`exiftool`) . | The saved JPEG has no EXIF, GPS, camera or timestamp metadata (redrawn bitmap, `CircleImagePipeline`); size is within the 2 MB bucket cap. | Needs a real geotagged HEIC from the camera roll. | |
| Upload / replace / remove | Set a picture, replace it, remove it, relaunch. | Persists across relaunch. **At this commit pictures are stored on the device, not uploaded to the `circle-avatars` bucket** (no Storage client in `InItSupabase`); a bucket object appearing means a newer build. | Real file storage; bucket policies need a live project. | |
| Clips | Pick a video for a clip. | Plays; size limit message if over. | Real video files. | |
| Contacts | Friends: find friends from contacts. | Prompt shows the contacts string; only matched, opted-in people appear; contacts are never messaged. Deny works. | Real address book and prompt. | |

## 5. Notifications

| Area | Steps | Expected result | Why the simulator cannot prove it | Pass/fail/notes |
|---|---|---|---|---|
| Permission prompt | Turn on a goal reminder. | System prompt appears at that action (not at launch). Denying shows an honest state. | Simulator notification behaviour differs and is not delivered in real conditions. | |
| Local reminders | Set a reminder a few minutes ahead; lock the phone. | Delivered on the lock screen at the set local time, with the goal title; tapping opens InIt. Note whether a rest day or an already-completed period still fires. | Real delivery while locked, Focus modes, notification summary. | |
| Wrapped ready | Enable the Wrapped-ready reminder (if present); wait for a period end or use the developer flow in a Debug build only. | One notification when Wrapped is ready; never repeated. **Only tested with an in-memory scheduler so far** (ACCOUNTABILITY_PLAN). | Never delivered on a device. | |
| Time zone / DST | Change the phone's time zone or cross a DST change; reopen. | Reminders move to the new local time; periods and streaks are not broken by the shift. | The simulator inherits the Mac's zone. | |
| No push | Confirm no remote-push prompt or token request. | None: the app has no `aps-environment` entitlement and sends no push. | n/a | |

## 6. Offline, background, lifecycle

| Area | Steps | Expected result | Why the simulator cannot prove it | Pass/fail/notes |
|---|---|---|---|---|
| Airplane mode | Enable airplane mode. Check in on goals, add a contribution, earn an achievement. Disable it. | Local entries stay; queued sync (achievement queue, contributions) reconciles when online (union, earliest wins); no duplicates. **Backend sync was verified only against fakes** (ACCOUNTABILITY_PLAN). | Real radio loss and real server reconcile. | |
| Kill and relaunch | Force-quit mid-focus-timer and mid-check-in; relaunch. | Focus timer resumes from timestamps; no lost or duplicated entries. | Real process termination and the data-protection state. | |
| Background suspend | Background the app for hours, reopen. | State intact; on foreground the app syncs Health, revising any day Health changed; stale presence is cleared. | iOS suspension and memory pressure. | |
| Locked-device first launch | Reboot the phone, do not unlock, trigger a reminder or Health event. | No crash; data files protected until first unlock. | Real data-protection classes. | |
| Time zone change | Fly-mode off, switch to a far time zone, reopen, check Today and streaks. | "Today" follows the local day; a day is not lost or doubled. | Real zone changes and calendar. | |
| DST | Test across a DST change (or set the clock). | Daily totals and sleep consistency treat the 23/25-hour day as a day. (Unit-tested; only real data confirms.) | Real timezone database and Health day boundaries. | |

## 7. Look, feel, accessibility

| Area | Steps | Expected result | Why the simulator cannot prove it | Pass/fail/notes |
|---|---|---|---|---|
| Small iPhone layouts | Use the smallest iPhone you have (SE-class, if any) in portrait. Visit Today, Goals, Circles, Milo, Profile, onboarding, editors. | No clipped text or hidden primary buttons; sheets scroll; keyboard does not cover fields. | Real screen scale, safe areas and keyboard. | |
| Glass tab bar | Scroll long lists with content under the floating tab bar; use Dynamic Type at the largest sizes. | The bar stays readable, hit targets are not hidden behind it, and content scrolls clear of it (UI test taps "avoid the floating tab bar" already). **(if present)** the liquid-glass effect renders (iOS 26) or falls back cleanly on iOS 18. | Real glass rendering and performance. | |
| Dynamic Type | Settings > Accessibility > Display & Text Size > Larger Text, up to AX5. | Text wraps rather than truncating key info; no overlap in cards, tab bar or onboarding. | Simulator renders it but full-flow checking is not done (ACCOUNTABILITY_PLAN notes the card check was not done). | |
| Dark mode | Toggle Appearance. | All screens use tokens and read well; no white flashes; Milo and cards legible. | Real display contrast and brightness. | |
| Reduce Motion | Settings > Accessibility > Motion > Reduce Motion. | Celebrations, onboarding scenes and Milo animations are replaced by simple fades or static states. | Real setting plus performance. | |
| Haptics | Complete a check-in, achieve a goal, long-press. | Tasteful, consistent haptics; none with Reduce Motion where gratuitous; none in silent-hostile cases. | The simulator has no Taptic Engine. | |
| Milo font | Open Milo and any speech/label text. | The Milo type style renders in the intended face. **(if present)** Chalkboard SE Bold only exists in the onboarding/Milo redesign branch, not this release candidate; mark N/A if the font is not Chalkboard SE Bold. | System font availability is the same, but real glyph rendering is only judged on a device screen. | |
| Achievement celebration deferral | Start a focus session; trigger an achievement (e.g. complete a goal) during it. | The celebration is **deferred** until the focus session ends or you leave it; then it shows once. | Real timing, backgrounding and focus lifecycle. | |

## 8. Performance sanity

| Area | Steps | Expected result | Why the simulator cannot prove it | Pass/fail/notes |
|---|---|---|---|---|
| Memory | Use Xcode's Memory gauge (Debug navigator) on the running device while paging all tabs; open the Milo and onboarding scenes. | No steady growth; no jetsam kill; no stack overflow crash. | Real memory limits, unified memory, jetsam. | |
| Battery and heat | Use the app normally for 30 minutes, then open Settings > Battery. | No unusual battery share or heat; region monitoring only while a saved gym exists. | Simulator has no battery model. | |
| Cold launch | Force-quit, launch. | Usable within a couple of seconds on a Release build. | Simulator speeds are not device speeds. | |
| Logs privacy | In Console.app with the device selected, use the app. | No emails, names or Health values appear unredacted (`<private>`). | Real device unified logging. | |

## 9. What was verified on the simulator versus what only hardware can show

Accurate to `docs/TRACKING.md` and `docs/ACCOUNTABILITY_PLAN.md` at this release candidate.

**Verified without hardware (package tests, SQL tests, simulator builds):**

- Pure logic: dedup and unit conversion, dwell and merge rules, rings, sleep consistency and weekly trend (including DST and time zones),
  insights trend and opt-in, thresholds and units, the sharing policy table, achievement engine (n-1/n boundaries, replay, out-of-order,
  backfill, rest days), Codable migrations, the rule that `InItSupabase` never mentions tracking events or HealthKit.
- iOS-only HealthKit type sets: the onboarding request equals the registry's four types, five nutrition types, per-measure types, ring and
  insight types, no respiratory rate (`HealthAuthorizationTests`, simulator).
- Sample-data sync end to end in the simulator (`TrackingUITests`), several UI flows by XCUITest on a simulator in earlier runs. The **full UI
  suite was not run on the final RC tip** because of machine load (ACCOUNTABILITY_PLAN), and UI tests were not run for this change at all.
- Group commitment backend (migration 0016, RLS, SQL tests) on a local Postgres 17; Supabase repositories compiled, parameter contract tested,
  **not exercised over HTTP and not applied to any hosted database**.
- Achievement offline queue and reconcile against `FakeAchievementRemote`; **not against a live backend**.
- Unsigned compile of the app for a generic iOS device (this change; see the hand-off for the exact command and result). Compiling is not running.

**Only hardware (or a live backend) can show:** the HealthKit entitlement and the real permission sheet; any real Health value (steps, distance,
workouts, sleep, mindful, flights, stand, rings, resting HR, HRV, VO2 max, nutrition); late watch sync; anchored workout queries; the Health observer
query while running, and the absence of background delivery; location region events and "While Using" behaviour; the real camera and its permission
prompt; EXIF/GPS stripping on a real photo; real notification delivery on a locked phone (local reminders, Wrapped-ready); Keychain session persistence;
Google's real sheet and URL-scheme return; email-confirmation round trip; process kill, suspension and memory behaviour; the 1 MB main-thread stack on
a Release build; haptics, glass rendering, Dynamic Type and Reduce Motion on a real screen; battery, thermal and jetsam behaviour; and everything that
needs a live Supabase project (sync, two-account group commitments, storage, deletion).

**Known gaps to expect, not to report as regressions:** deleted Health workouts are not removed from InIt; no background Health delivery; no phone sign-in; no
Sign in with Apple; server account deletion unavailable; circle pictures stay on the device at this commit; the Chalkboard SE Bold Milo font and some
onboarding polish live on a different branch than this release candidate.
