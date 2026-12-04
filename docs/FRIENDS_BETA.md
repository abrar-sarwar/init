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
3. **Done (code), not applied:** personal goal sync (0041, ADR 0039).
4. **In progress:** security migration 0042.
5. **Next:** crash, error and feedback reporting (Phase 9 of the brief).
6. Remaining `stabilize/*` commits, once that session marks them reviewed.
7. Notifications, only when its session says it's committed and verified and you approve.
8. AI stays off for the beta.

## 3. What changed on this branch
| Change | Where | Evidence |
|---|---|---|
| Unreadable local files are moved aside (`<key>.unreadable-<ms>.json`), never overwritten; save errors logged | `LocalStore` | `LocalStoreQuarantineTests` (verified) |
| Phone sign-in only with `SUPABASE_PHONE_AUTH=YES`; Google only when configured | `AuthFlowView`, `SessionController`, config | `ConfigurationLoaderTests` (verified); UI not run |
| Forgot password with an emailed code | `PasswordResetView(Model)`, `SupabaseAuthRepository` | `PasswordResetTests` (verified). The hosted email template must include `{{ .Token }}`: **not done, owner** |
| Failed profile load shows "Try again", never onboarding | `SessionController.profileUnavailable` | `ProfileUnavailableTests` (verified) |
| Offline launch with an expired token stays signed in | `SupabaseAuthRepository.currentState` | Not run against a real network drop |
| Sample data only without a backend | `AppContainer.seedsSampleData` | Full package suite passes; not run on a device |
| Owner-only goal and check-in sync with an outbox | `GoalSyncEngine`, `SupabaseGoalBackup`, 0041 | `GoalSyncTests` (see run log); **0041 not applied; not run against Supabase** |

## 4. Installing on friends' phones (no TestFlight)
Xcode on this Mac is signed in with a **free Personal Team** (`isFreeProvisioningTeam = 1`).

**With the free account (what works today):**
- Each friend's iPhone has to be connected to this Mac (cable, or Wi-Fi pairing after the first cable connection).
  Developer Mode must be on, and you install from Xcode or `scripts/deploy-iphone.sh`.
- The install **expires after 7 days**. Reinstalling the same way refreshes it and keeps the app's data.
- The repo's install doc records a limit of about 3 devices. Apple doesn't publish the free-tier limits.
- No push notifications, no Sign in with Apple.
- **This doesn't meet the beta's goal** of friends using it without you, because every renewal needs their phone
  at your Mac.

**With the Apple Developer Program ($99/year):**
- **Ad hoc:** register each friend's device id (up to 100 iPhones a year). Build once, and share the `.ipa` through an
  HTTPS install link, Apple Configurator, or Finder. Installs last as long as the profile (up to a year). Adding a
  friend means a new build with their device in the profile.
- **TestFlight:** no device ids, up to 10,000 testers, updates through the TestFlight app. You asked for no TestFlight
  yet. It's still the simplest legitimate route once you're paid.
- Either way, backend changes deploy on their own (Supabase migrations and functions). Swift changes always need a
  new signed build and a reinstall. Vercel can't update the app.

Updates keep accounts and data as long as the bundle id (`com.initapp.ios.dev`) and the signing team stay the same.
App data survives a reinstall over an existing install. Deleting the app deletes local data. With goal sync applied,
goals and check-ins come back after sign-in.

## 5. Release test matrix
Status values: Verified / Partially verified / Failed / Blocked (external) / Not tested.

| Area | Status | Evidence / blocker |
|---|---|---|
| Package unit tests (whole suite) | Verified | `swift test` on this branch, 2026-12-04 (see §7) |
| Lint (swiftformat) | Verified | 0 files need formatting |
| App build (Xcode) / UI tests | Not tested | Not run on this branch yet |
| Clean install / upgrade install on a phone | Not tested | Needs a phone |
| Google sign-in on a phone | Blocked | Needs a phone; never run for real |
| Phone (SMS) sign-in | Blocked | No SMS provider (Twilio etc.) on the hosted project: cost plus CAPTCHA setup |
| Email sign-up / sign-in | Partially verified | Unit tests; hosted auto-confirm is on |
| Password reset | Partially verified | Unit tests; hosted email template not changed yet |
| Onboarding | Partially verified | Earlier simulator runs on `main`; not rerun on this branch |
| Goals / check-ins / weekly counting | Partially verified | Stabilization tests (Phases 1-4); no device |
| Goal sync across reinstall / second device | Partially verified | Engine tests with an in-memory server; 0041 not applied |
| HealthKit | Not tested | Needs a phone with Health data |
| Circles / friends / commitments (multi-user) | Not tested on this branch | Earlier three-account simulator run on rc1 (2026-12-02) |
| Cross-account security | Partially verified | Static SQL review; 0042 drafted, not applied |
| Offline / poor network | Partially verified | Engine and profile tests simulate failures; no device |
| Crash reporting / feedback | Not built yet | Next |
| Account deletion | Partially verified | Existing tests; 0025 applied on hosted |
| Notifications | Not in this beta yet | Separate branch |

## 6. Needs you (blockers)
1. **Apple Developer Program**, if friends should use it without coming to your Mac every 7 days.
2. **Apply migrations 0041 (and 0042 once reviewed) to the hosted project.** I don't apply hosted migrations
   without your explicit go-ahead. Then set `SUPABASE_GOAL_SYNC = YES` in `Config/Secrets.Development.xcconfig`.
3. **Supabase dashboard (Auth > Email Templates > Reset Password):** add the code `{{ .Token }}` to the email.
4. **Email confirmation:** turning it on closes the contact-discovery impersonation hole. The app already handles
   "check your email". The confirmation link still opens a web page; a code-based confirmation is a follow-up.
5. **Backups:** check the plan's backup retention, or take a manual `pg_dump` before applying 0041.
6. **Phone sign-in:** choose whether to pay for an SMS provider (Twilio Verify is about $0.05 per verification).
   Until then the button stays hidden.
7. **Physical devices:** two iPhones with separate accounts for the multi-user and HealthKit passes.

## 7. Run log
- 2026-12-04 `swift build --build-tests` and `swift test` on `release/friends-beta` before goal sync: all suites
  passed (1,426 tests). `swiftformat --lint .`: clean.
