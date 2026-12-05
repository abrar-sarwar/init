# InIt v0.1.0 Friends Beta: audit, plan and release status

Branch: `release/friends-beta` (worktree `~/dev/init-beta`), cut from `main` on 2026-12-04. This document is
the single place for the beta's state. Every claim is labelled with how it was checked. **Verified** means it was
run and passed here. **Not verified** means it wasn't. The rest are labelled as they apply.

## 1. Repository audit (2026-12-04)

### Branches and worktrees
| Branch (worktree) | State | In the beta? |
|---|---|---|
| `main` (`~/dev/init`) | Onboarding V4, new icon and AI foundation (PR #2, `AI_MODE=off`) are merged; pushed | Yes, merged through `fbe5712` |
| `fix/xcode26-typecheck` (`~/dev/init-xcode26fix`) | 1 commit, clean | Yes, merged |
| `stabilize/core` (`~/dev/init-stabilize`) plus `stabilize/{dashboard,icons,layout,settings}` | Phases 1-4 and 8-10 committed; another session is still working on it | Yes, the committed state at `e940d1c`. Two newer `stabilize/settings` commits are not in core yet |
| `feature/notification-system` (`~/dev/init-notifications`) | Much of it uncommitted; migration 0032 is being rewritten; its owner session asked not to integrate yet | **No**, waiting for its session and the owner's approval |
| `feature/init-ai-foundation` (`~/dev/init-ai`) | Its first part is already in `main` (off). Next phase is uncommitted. 0031 has a lock-order deadlock, fixed as 0040 (not committed yet) | **No** further AI. Stays off |
| `feature/health-goals-milo-costumes`, `feature/social-focus-challenges`, `feature/pea-pod-redesign`, `feature/liquid-glass` | Snapshots from Nov 30, about 280 commits behind; mostly superseded | **No**. Archive, don't merge |
| 32 other worktrees (fully merged, clean) | Removed 2026-12-04; branches kept | n/a |

Number reservations agreed between the sessions:
- Migrations: 0031 AI, 0032 notifications, 0033 stabilize/settings, 0040 AI fix, **0041+ beta**.
- ADRs: 0031/0032/0035/0037 stabilize, 0033 AI, 0034 notifications, 0036 settings, 0038 AI, **0039+ beta**.

### Backend
- **Hosted Supabase project `init`:** migrations 0001-0030 applied on 2026-12-02 (per `docs/DEPLOYMENT.md`; the
  migration table was not re-read). 0031 (AI, on `main`) is **not applied**. That's harmless while `AI_MODE=off`.
- **Read-only CLI checks, 2026-12-04:** no Edge Functions deployed, no function secrets set. The backup list is empty
  and PITR is off, so the plan's daily backups are not downloadable from the CLI. **Backups are a real gap.**
- **Vercel:** only the static `web/` site (landing, privacy, support). The app doesn't need it at runtime. The Vercel
  CLI isn't installed here.
- **Mac dependency:** none at runtime when the build uses the hosted config (`Config/Secrets.Development.xcconfig`
  points at `*.supabase.co`). `scripts/alpha-backend.sh xcconfig --force` would point builds back at the Mac. Don't
  run it for beta builds.

### What the audits found (three read-only audits plus my own checks)
**Data that could be lost:**
- Goals, all check-ins, streaks, completions, dashboard layout and focus history lived only on the phone. Fixed for
  goals and check-ins (§3).
- An unreadable local file was read as empty, then overwritten. Fixed.
- A failed profile load sent a returning user to onboarding, which overwrote their profile. Fixed.
- An expired token while offline signed people out. Fixed.
- Profile photos, banners, circle pictures, circle chat and clips never leave the device, so friends never see them.
  Open (§6).
- Circle challenges, circle goals and growth are local per device, even with the backend on. Open.

**Sign-in:**
- The phone button was shown with no SMS provider. Fixed: hidden behind `SUPABASE_PHONE_AUTH`.
- There was no password reset. Fixed: emailed code.
- The Google button showed even when not configured. Fixed.
- Real Google sign-in has never been run on a phone. Open: needs a device.

**Beta builds seeded sample people, circles and goals into real accounts.** Fixed: sample data only when there's no
backend.

**Security (backend audit):**
- HIGH: a circle owner could add any user to a circle. In progress: migration 0042.
- HIGH (hosted): email auto-confirm lets someone register another person's email, which then matches in contact
  discovery. Owner decision needed (§6).
- MEDIUM: location and motion check-in times were readable on shared goals. In progress: 0042.
- MEDIUM: joining a public circle makes you a "circle-mate" of everyone in it. Open.
- MEDIUM: several social RPCs have no rate limit. Open.
- MEDIUM: the local alpha stack is exposed on the LAN with default keys. Don't run it on shared Wi-Fi.

Full write-up: `docs/security/FRIENDS_BETA_SECURITY_REVIEW.md`.

## 2. Integration plan (order)
1. **Done:** `main` + Xcode 26 fix + Onboarding V4 + `stabilize/core` (committed state).
2. **Done:** data-safety and sign-in fixes (this branch).
3. **Done:** personal goal sync (0041, ADR 0039), applied to hosted 2026-12-04 and verified there.
4. **Done:** security migration 0042, applied to hosted 2026-12-04. 0045 (discovery) applied to hosted 2026-12-05.
5. **Done:** crash, error and feedback reporting (0043).
6. Remaining `stabilize/*` commits, once that session marks them reviewed.
7. Notifications, only when its session says it's committed and verified and you approve.
8. AI stays off for the beta.

## 3. What changed on this branch
| Change | Where | Evidence |
|---|---|---|
| Unreadable local files are set aside (`<key>.unreadable-<ms>.json`), never overwritten; save errors logged | `LocalStore` | `LocalStoreQuarantineTests` |
| Phone sign-in hidden unless `SUPABASE_PHONE_AUTH=YES`; Google shown only when configured | `AuthFlowView`, `SessionController` | `ConfigurationLoaderTests`; UI helpers updated (`e1cbd71`) |
| Forgot password with an emailed code | `PasswordResetView(Model)` | `PasswordResetTests`; hosted template not changed yet (owner) |
| New email accounts confirmed with an emailed code, in the app | `SignUpCodeView`, `SupabaseAuthRepository: SignUpConfirming` | `SignUpConfirmationTests`; needs confirmation turned on (owner) |
| A failed profile load offers "Try again", never onboarding | `SessionController.profileUnavailable` | `ProfileUnavailableTests` |
| Offline launch with an expired token stays signed in | `SupabaseAuthRepository.currentState` | Code path only; not run with a real network drop |
| Sample people, circles and goals only in builds without a backend | `AppContainer.seedsSampleData` | Package suite |
| Owner-only goal and check-in sync (outbox, retries, tombstones; Health never sent) | `GoalSyncEngine`, `SupabaseGoalBackup`, 0041 | `GoalSyncTests` (8), hosted test `HostedBetaIntegrationTests` |
| Feedback (with screenshot), MetricKit crash/hang reports, handled-error reports | `FeedbackView`, `DiagnosticsReporter`, 0043 | `BetaFeedbackTests` (6), `beta_feedback.sql` (13), hosted checks |
| Circle owners can't add people without consent; sensor check-in times hidden from viewers | 0042 | `friends_beta_security.sql` (22), hosted checks |
| Contact discovery by email needs an address Google/Apple verified | 0045, applied to hosted 2026-12-05 | `discovery_proven_email.sql` (4) on a copy of production |
| One celebration per goal when a restore or sync finds several periods at once | `AchievementEventPublisher` | `RestoredHistoryCelebrationTests` (5); the replay test fails on the old code |
| Friends' progress refreshes while the app is open (Today every 60 s, an open circle every 30 s) | `TodayViewModel.refreshShared`, `RootTabView`, `CircleDetailView` | `sharedRefreshIsQuiet`; not observed on two devices |
| Hosted check scripts | `scripts/hosted-beta-check.sh` | Run 2026-12-04, see section 7 |
| Install script for friends' iPhones | `scripts/beta-iphone.sh` | `check` run; `install` needs a phone |

## 4. Hosted backend (Supabase project `init`, `gsrjkyklwiviisdonncn`)
**Applied on 2026-12-04, with the owner's authorization:** 0041, 0042 and 0043, and only those (`supabase db push`
from a migrations folder without 0031). The hosted history now reads 0001-0030 (no 0022/0026, as before), then 0041,
0042 and 0043. **0031 (AI) is still not applied.** Because hosted now has 0041-0043 but not 0031, the next push of
0031 needs `--include-all`.

What happened, in order:
1. **Backup.** Roles, schema and data dumped to `~/dev/init-backups/hosted-20261204-1507/` (outside the repo,
   checksummed). Restored into a disposable container: row counts matched production (5 users, 5 identities,
   5 profiles, 1 circle, 1 member, 0 files).
2. **Rehearsal.** The three migrations were applied to that copy of production, twice (re-runnable), and their SQL
   tests passed there.
3. **Conflict check.** The other sessions' pending migrations (0032 notifications, 0033/0034 stabilize, 0040 AI) touch
   none of the tables or policies these change. 0034 adds its own storage bucket.
4. **Hosted schema check.** Hosted has newer Supabase storage triggers. They only guard lifecycle columns, which
   0043's bucket insert leaves empty.
5. **Apply and verify.** Afterwards: the policies, RLS and effective privileges were as designed (anon has nothing;
   owners can read, insert and update their own documents; report senders can only insert), and existing data was
   unchanged.

**Recovery:** `~/dev/init-backups/hosted-20261204-1507/RESTORE.md` covers two paths: undoing only 0041-0043 (all
additive), or a full restore, which was rehearsed. One finding: the CLI's schema dump drops the repo's REVOKE
statements, so a full restore rebuilds the schema from the migrations and loads only `data.sql`. PITR is off.

**No Mac dependency.** The beta build's only server is `https://gsrjkyklwiviisdonncn.supabase.co`, with the
publishable key. AI is off. There are no Edge Functions or custom servers. `scripts/beta-iphone.sh` refuses
localhost and LAN builds. Health check: auth 200, storage 200, and REST refuses anonymous callers as expected.

**Vercel:** not needed at runtime. Moving Supabase work there would add a second backend for nothing. Vercel only
serves the static `web/` pages (privacy, support).

**Not built (server side):** the storage cleanup job, which needs the service role, so it belongs in an Edge Function
or scheduled job, never the app. Supabase blocks SQL deletes of files, so 0025 queues them for that job. Until it
exists:
- deleted circles' pictures stay in storage;
- deleted accounts' feedback screenshots stay in storage.

There are 2 synthetic test screenshots in `beta-feedback` you can delete in the dashboard.

## 5. Sign-in

### Google
| Check | Result |
|---|---|
| Hosted provider | Google is enabled (`/auth/v1/settings`) |
| App flow | Native GoogleSignIn SDK, SHA-256 nonce, `signInWithIdToken`; cancel and network errors mapped (unit and UI tests with the labelled test double) |
| Built app | `GIDClientID` set (`*.apps.googleusercontent.com`), server client id set, URL scheme = reversed client id |
| Real Google account, on a simulator or phone | **Not tested.** It needs a person to type a Google password |
| Will friends be allowed in? | **Unknown from here.** In Google Cloud > OAuth consent screen, check the Publishing status. In **Testing**, only listed test users (max 100) can sign in; everyone else sees "Access blocked". With only `openid`, `email` and `profile` scopes, **Publish app** needs no Google review |
| Supabase accepts the iOS client | Not checked: the Authorized Client IDs and Skip-nonce settings aren't readable with the publishable key. The first real sign-in proves it |

### Email
- Hosted today: email auto-confirm is **on**, phone is off, and Supabase's built-in mail sender is in use.
  **The built-in sender only delivers to the project's team members, a few emails an hour.** Your friends would
  get no confirmation or reset emails until you add a mail provider (owner steps, section 9).
- The app is ready for confirmation codes and reset codes. It shows a code screen and never sends people to a web page.
- **Discovery impersonation** (someone registers your friend's email and is "found" as them): fixed by 0045 (applied 2026-12-05). Email discovery then needs a Google-verified address.

## 6. Installing on friends' phones (no TestFlight)
Xcode here is signed in with a **free Personal Team**. That means:
- **Installs expire after 7 days.** Reinstalling refreshes the install and keeps the app's data.
- **Every install and renewal needs the phone connected to this Mac** (cable, or Wi-Fi after the first pairing),
  with Developer Mode on.
- Apple doesn't publish a device cap; the repo's install doc noted about 3.
- No push notifications and no Sign in with Apple. Neither is in this build: its only entitlement is HealthKit.

Workflow (`scripts/beta-iphone.sh`):
1. `check`: config is hosted-only; the beta flags are on; phone sign-in hidden; Google id present; AI off; a
   Release-Development device build compiles.
2. `install [UDID]`: build number = commit count, same bundle id (`com.initapp.ios.dev`), installs over the old
   app (data kept), launches, prints the installed version.
3. `version [UDID]`: which build is on the phone.
4. `logs [UDID]`: InIt's log lines (subsystem `com.initapp.ios`: celebrations, storage, reminders) from the phone.

With the paid Apple Developer Program, ad hoc (up to 100 devices, about a year) or TestFlight would remove the 7-day
limit and the trips to the Mac. That's your call; nothing here buys or changes an Apple account.

## 7. Release test matrix (2026-12-04)
Statuses: Passed / Failed / Partially verified / Blocked / Not tested.

### Unit tests (SwiftPM, `swift test`, macOS)
| Suite | Status | Evidence |
|---|---|---|
| Whole package | Passed | About 1,460 tests in 8 runs, 0 failures (run log). Includes `GoalSyncTests`, `BetaFeedbackTests`, `RestoredHistoryCelebrationTests`, `SignUpConfirmationTests`, `PasswordResetTests`, `ProfileUnavailableTests`, `LocalStoreQuarantineTests` and 42 schema-contract checks |
| Lint (`swiftformat --lint`) | Passed | 0 files need formatting |

### Database tests (disposable local Postgres, `ghcr.io/supabase/postgres:17.12.0.002`)
| Test | Status | Evidence |
|---|---|---|
| All migrations apply (fresh) | Passed | `db-test.sh`, exit 0, 0001-0043 |
| SQL suites, fresh database (0001-0045) | 29 of 30 passed | `integration_chain.sql` needs `auth.sessions`, which the bare image lacks. It failed the same way before this branch |
| 0041-0043 on a copy of production | Passed | Applied twice. `personal_goal_sync` 12, `friends_beta_security` 22, `beta_feedback` 13 |
| 0045 on a copy of production | Passed | `discovery_proven_email` 4, `contact_discovery` |
| Full restore from backup | Passed | Migrations as postgres, then data; counts and privileges correct |

### Hosted integration (real project, throwaway accounts deleted afterwards)
| Area | Status | Evidence |
|---|---|---|
| RLS on 0041/0043 tables; Health refused; no hard delete; anon denied | Passed | `hosted_beta_check.py`, 40/40 (2026-12-05) |
| 0045: an email/password account isn't discoverable by its unproven email, even when opted in | Passed | same |
| 0042 consent: an owner can't add a member; joining needs an approved request | Passed | same |
| Social path: friends, circle by request, shared commitment, progress seen by the other account, third account denied, leaving removes access | Passed | same |
| Refresh-token rotation; account deletion ends the session | Passed | same |
| App's goal sync: reinstall restore, offline outbox, edit/delete across installs, no duplicates, Health stays local, stranger sees nothing | Passed | `HostedBetaIntegrationTests`, 8.4 s |
| App's feedback (with screenshot, retried) and diagnostics (queued, retried) | Passed | same |
| Realtime updates | Not applicable | No Realtime channels. Timed refresh instead (section 3) |
| Email delivery to outside addresses | Blocked | Built-in sender (owner: mail provider) |
| Google OAuth | Not tested | Needs a person with a Google account |

### Simulator UI tests (XCUITest, iPhone 16 Pro simulator, iOS 27.2, Xcode 27.2)
| Run | Status | Evidence |
|---|---|---|
| Full suite, 84 tests (2026-12-04/05) | **Failed: 39 passed, 25 failed, 30 skipped.** Not a usable verdict | The Mac ran at load averages of 220-380 (other sessions' simulators, builds and Docker). The run took 16.7 h; single tests took up to 10,673 s |
| Failures that are XCTest timeouts, not app assertions | Inconclusive | Tour (3), Focus previews/session, "Timed out while synthesizing event / evaluating UI query", buttons present but never hittable (Google sign-out, check-in save) |
| Failures that are app assertions and need a rerun on a quiet Mac | **Open** | Apple Health onboarding step (2: readings list vs "nothing to count"), circle identity surfaces (3), invite code shown to owner, dashboard rearrange, gym form (`onboarding.health.connect` missing), stabilization showcase (Milo suggestions), sample-data label on tracked entries, focus timer elapsed time |
| Welcome screen expects Google | Fixed | Caused by this branch hiding Google where it can't work; helpers updated (`e1cbd71`) |

Next: rerun the failing classes one at a time when the Mac is quiet. Until then, the simulator UI suite does not
support a release decision.

### Physical-device tests
| Area | Status |
|---|---|
| Install, update over an existing install, 7-day renewal | Not tested (no phone connected) |
| Google sign-in on a phone | Not tested |
| HealthKit permissions and readings | Not tested |
| Two phones: shared progress appearing within about a minute | Not tested |
| MetricKit crash delivery (next launch after a crash) | Not tested |
| Cold start, scrolling, memory and battery on a real device | Not tested |

### Performance
Not measured. This Mac ran at load averages of 70-230 all day, because of other sessions, simulators and Docker.
Timings from it would be noise. A baseline needs an idle Mac or, better, a phone (Instruments: App Launch, SwiftUI,
Allocations). Changes in this branch that affect cost:
- A 60 s shared refresh on Today and a 30 s refresh in an open circle, foreground only.
- Goal sync pulls at most every 10 minutes.
- Pushes batch whole outboxes.

## 8. Known issues
- **7-day installs** on the free account. Each friend needs a trip to the Mac every week.
- **Emails don't reach friends** until a mail provider is set up. So email sign-up with confirmation, and password
  reset, aren't usable yet. Google sign-in isn't affected.
- **Google sign-in has never run against a real Google account.** The consent screen may still be in Testing.
- Photos (profile, banner, circle picture), circle chat, clips, circle challenges and circle goals are **on this phone
  only**. Friends don't see them.
- Friends' progress appears within about a minute, not instantly.
- No storage cleanup job, so files from deleted accounts and circles remain (section 4).
- Crash reports arrive when the person next opens the app, not at the moment of the crash. Handled errors are sent
  right away once someone is signed in.
- The original missing-celebration report (1.2) is still not reproduced. A related replay bug was found and fixed, and
  celebration decisions are now logged (`scripts/beta-iphone.sh logs`).
- Notifications (separate branch) and AI (off) are not in this beta.

## 9. Owner steps (in this order)
1. ~~Decide on 0045~~: done. Applied 2026-12-05 at your request (backup `~/dev/init-backups/hosted-20261205-1527-pre0045/`).
2. **Google Cloud Console > APIs & Services > OAuth consent screen:**
   - Check that User type is **External**.
   - Fill in the app name, support email and privacy link (`web/privacy.html` once it's on Vercel).
   - Set **Publishing status to In production**. With only openid/email/profile there's no review.
   - If you keep it in Testing, add each friend's Gmail under Test users.
3. **Supabase > Authentication > Sign In / Providers > Google:**
   - Check that **Client IDs** lists both the web client id and the **iOS client id**, comma-separated.
   - Leave "Skip nonce check" **off**; the app sends a nonce.
4. **Supabase > Authentication > Emails > SMTP Settings:** add a mail provider, for example Resend (free tier about
   100 emails/day; verify a domain you own) or Postmark. Without one, friends receive nothing.
5. **Authentication > Emails > Templates:** in **Confirm signup** and **Reset Password**, include the code, e.g.
   `<p>Your InIt code: <strong>{{ .Token }}</strong></p>`.
   Keep the link too if you like; the app uses the code.
6. **Authentication > Sign In / Providers > Email:** turn **Confirm email** on, only after steps 4 and 5. Then, if
   you want confirmed emails to count for discovery again, run in the SQL editor:
   ```sql
   create or replace function init_discovery.trusts_confirmed_email() returns boolean
     language sql immutable set search_path = '' as $f$ select true $f$;
   ```
7. **Storage > beta-feedback:** delete the two synthetic test screenshots (folders named with deleted test-account ids).
8. **Devices:** your iPhone and a friend's. Run `scripts/beta-iphone.sh check`, then `install`. Sign in with Google on
   both, create a circle, invite, check in, and watch the other phone (section 7, physical-device rows).
9. Optional: the Apple Developer Program, if weekly trips to the Mac are too much.

### Reading feedback and crash reports
- **Table Editor > `beta_feedback`** (newest first by `created_at`): kind, message, app version, build, iOS, model,
  `screenshot_path`.
- **Storage > `beta-feedback`**: the screenshot at `screenshot_path` (`<user id>/<feedback id>.jpg`). Download it there.
- **Table Editor > `beta_diagnostics`**:
  - `kind` is `crash` or `hang` (MetricKit, delivered at the person's next launch) or `error` (sent right away:
    `goal-sync`, `sign-in.google`, `sign-in.email`, `sign-up.confirm`).
  - `detail` holds Apple's JSON for crashes, or the error's type and case.
- Who sent it, in the SQL editor:
  ```sql
  select f.created_at, p.handle, f.kind, f.message, f.app_version, f.build, f.screenshot_path
  from public.beta_feedback f left join public.profiles p on p.id = f.user_id
  order by f.created_at desc;
  ```
- Reports never contain passwords, tokens, messages, goal content or Health data. Error reports carry only an error's
  type and case, never its message. Deleting an account deletes its rows (`on delete cascade`).

## 10. Rollback
- **App:** reinstall an earlier build from its commit with `scripts/beta-iphone.sh install`. Same bundle id, so data is
  kept. The build number is the commit count, so an older build has a lower number; if iOS refuses to downgrade,
  delete and reinstall (goals and check-ins come back from the server).
- **Features without a rebuild:** none. Flags are build settings.
- **Features with a rebuild:** set `SUPABASE_GOAL_SYNC` or `SUPABASE_BETA_REPORTS` to `NO` in
  `Config/Secrets.Development.xcconfig` and reinstall.
- **Database:** `RESTORE.md` in the backup folder. 0041-0043 are additive and can be undone on their own.
- **Branch:** nothing has been merged to `main` or pushed. `release/friends-beta` is local.

## 11. Release notes: InIt v0.1.0 (friends beta)
- Sign in with Google or email. Forgot password and new-account confirmation use emailed codes in the app.
- Your goals and check-ins are saved to your account and come back on a new phone. Apple Health readings stay on the
  phone.
- Friends, circles and shared commitments: see each other's progress, updated about every minute while the app is
  open.
- Send feedback from Profile, with a screenshot. Crash reports reach us automatically.
- Onboarding V4, the new icon, and the stabilization work (correct weekly counting, one source of truth for
  progress, an editable Today, SF Symbols throughout).
- Privacy: circle owners can't add you without your consent; location and motion check-in times aren't shown to
  others.

## 12. Run log
- 2026-12-04: `swift build --build-tests` and `swift test` before goal sync: all passed (1,426 tests). Lint clean.
- 2026-12-04: after goal sync, 0041-0043, feedback, the celebration fix, the shared refresh and email confirmation:
  all package suites passed (469 + 763 + 88 + 55 + 53 + 17 + 13 tests). Lint clean.
- 2026-12-04: disposable databases as in section 7.
- 2026-12-04: backup at 15:07; 0041-0043 pushed; hosted verification; `hosted_beta_check.py` 38/38;
  `HostedBetaIntegrationTests` passed; hosted counts back to 5 users and 0 documents afterwards.
- 2026-12-04: app build (Xcode 27.2, Debug-Development, simulator): BUILD SUCCEEDED.
- 2026-12-05: full UI suite (iPhone 16 Pro simulator, iOS 27.2) under extreme load: 39 passed, 25 failed,
  30 skipped (section 7).
- 2026-12-05: notifications session applied 0032 to hosted (its owner approval). Hosted history: 0001-0030, 0032,
  0041-0043.
- 2026-12-05: backup `hosted-20261205-1527-pre0045` (5 users, 5 identities, 5 profiles). Rebuilt production's shape
  (0001-0030, 0032, 0041-0043) in a disposable database, loaded the data, applied 0045 twice; discovery, contact,
  goal-sync, security and feedback SQL suites passed. Dry run pushed only 0045; applied; hosted history now ends
  0041, 0042, 0043, 0045. anon can't call `match_contacts`, API roles can't call `init_discovery.*`, the switch reads
  false, counts unchanged. `hosted_beta_check.py` 40/40.
- 2026-12-05: fresh database, 0001-0045 apply; 29 of 30 SQL suites pass (`integration_chain` needs `auth.sessions`).
