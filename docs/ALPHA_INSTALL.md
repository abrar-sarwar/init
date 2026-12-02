# InIt internal alpha: install on your iPhone and run it

This is the short, exact path for putting the integrated build on **your own iPhone** for **internal alpha testing**. It is
not a production or App Store build. Everything runs on your Mac and your phone; **no hosted database is touched and no
migration is applied anywhere hosted.** (`docs/DEVICE_INSTALL.md` is the long reference: signing details, hosted Supabase,
Google Sign-In. It predates the final build in places; this file wins where they differ.)

- Branch: `main` (the integrated baseline: accountability, onboarding, circle identity, Goal Matching, Focus Mode 2.0), worktree `~/dev/init`. It was `release/accountability-rc1` in `~/dev/init-rc` before 2026-12-02; that worktree still works but is behind.
- The build installed is **Release-Development**: a development-environment app (sample data labelled as development data,
  no Developer Tools), bundle id `com.initapp.ios.dev`, display name "InIt Dev".
- Data lives in a database on **your Mac** (Docker). The Mac must be on, awake, on the same Wi-Fi as the phone, with the
  backend running, for sign-in, circles, commitments and syncing to work.

## What you need

| Need | Check |
|---|---|
| A Mac with Xcode 16 or newer (this was built with Xcode 27.2), signed in to your Apple ID in Xcode | Xcode > Settings > Accounts |
| iPhone on iOS 18 or newer, cable, **Developer Mode on** (Settings > Privacy & Security > Developer Mode, then restart), Mac trusted | the phone must show as available: `xcrun devicectl list devices` |
| Homebrew tools: `brew install xcodegen supabase/tap/supabase` | |
| Docker Desktop installed **and running** | the whale icon is steady |
| Phone and Mac on the same Wi-Fi network | |

Your phone appeared as `unavailable` when this was prepared (not plugged in / not unlocked). Plug it in, unlock it, tap Trust.

## Steps

```bash
cd ~/dev/init

# 1. Start the backend on your Mac (first run pulls images and applies the 30 migrations: a few minutes).
scripts/alpha-backend.sh start

# 2. Write the app's (gitignored) config: the Wi-Fi URL of your Mac and the local publishable key.
#    Your 10-character Apple team id is in Xcode > Settings > Accounts > (your team).
INIT_DEVELOPMENT_TEAM=ABCDE12345 scripts/alpha-backend.sh xcconfig

# 3. Generate the Xcode project and check your setup (read-only list of PASS/WARN/FAIL).
make generate
scripts/device-preflight.sh

# 4. Build, install over any previous install (keeps data) and launch on the connected phone.
scripts/deploy-iphone.sh --skip-tests
```

Prefer Xcode? `open InIt.xcodeproj`, scheme **InIt-Development**, Product > Scheme > Edit Scheme > Run > Info > Build
Configuration **Release-Development** (not Debug: Debug overflowed the 1 MB main-thread stack on a real iPhone), destination
your iPhone, Run.

On the phone, the first time:
1. Settings > General > VPN & Device Management > your Apple ID > **Trust**, then open "InIt Dev".
2. Allow **Local Network** when asked (that is how the phone reaches your Mac).
3. Sign up with **email and password** (the local backend has email confirmation off, so you get in straight away).
   Google and phone-SMS sign-in are not configured for this alpha.

### Before you rely on it

Open `http://<your Mac's Wi-Fi address>:62101/auth/v1/health` in the phone's Safari (the address is printed by
`scripts/alpha-backend.sh status`). Any JSON answer, even "No API key found", means the phone can reach the backend. If it
cannot: same Wi-Fi? Mac asleep? macOS firewall on (System Settings > Network > Firewall; allow Docker)? The Wi-Fi address
changes with the network: after it changes run step 2 again with `--force` and step 4 again.

### Everyday commands

| Do | Command |
|---|---|
| See URL and key | `scripts/alpha-backend.sh status` |
| Stop the backend (data kept) | `scripts/alpha-backend.sh stop` |
| Start it again / apply new migrations | `scripts/alpha-backend.sh start` |
| Wipe the alpha database and start over | `scripts/alpha-backend.sh reset` (asks you to type RESET) |
| Install a newer build | `scripts/deploy-iphone.sh --skip-tests` |

A free Apple ID's install expires after 7 days: run step 4 again to refresh.

### Trying it with friends (two accounts)

A second account on the **iOS simulator** works against the same backend (it reaches your Mac too): build the same scheme
for a simulator, sign up with a different email, join the circle with the invite code from your phone.
A circle made on the phone is **Invite only** or **Open** to get a code (the default, Private, has no code on purpose: the
create screen says so and offers "Use an invite code").

## What to try first (about 10 minutes)

1. Sign up, go through onboarding (the Apple Health step asks only for what your first commitments need; Sleep is an
   optional switch, off by default).
2. Circles tab: create a circle (Invite only), read the code, share it.
3. Create a group commitment (Together, steps), choose **Count it for me**: the app asks Health for steps only.
4. Walk. Pull to refresh Today after a while: your contribution should arrive (Health delivery is not instant).
5. Profile: Frames & banners, Achievements, Wrapped.

## What is verified, and what is not

**Verified on this Mac (internal alpha readiness, not production):**
- The final integrated tree builds: package build with 0 errors and 0 warnings, 1,199 package tests pass, lint clean,
  and a **Release-Development build for a generic iOS device** (unsigned) succeeded. 83 Swift concurrency warnings remain
  (main-actor isolation notes, mostly in the onboarding art); none are errors.
- 29 database migrations apply on a fresh real Supabase stack and as an upgrade; all SQL security tests pass; 69 + 32
  two-account API checks pass with real sign-in sessions (`docs/TWO_ACCOUNT_VERIFICATION.md`).
- The alpha backend script started a stack from the repo's migrations, answered on the Mac's **Wi-Fi address**, signed a user
  up through it, and refused anonymous reads of private tables.
- In the real app on the iOS **simulator** against a real local stack, with three accounts: sign-up, onboarding, an
  invite-only circle joined by code, a shared commitment, automatic contributions, a circle achievement, a profile banner
  reward claimed, equipped and seen by the other account, account deletion, and a "second device" check. The details and
  the one failure are in `docs/E2E_FLOW_VERIFICATION.md`.

**NOT verified (do not mistake alpha readiness for production readiness):**
- **Nothing was installed on or run on your phone by an agent.** All of this is simulator and API evidence.
- **Real HealthKit.** The simulator runs used a clearly named, debug-only stand-in for the Health read (absent from Release
  builds, checked). Real steps, sleep, workouts, rings, late watch sync, revoked access: use `docs/DEVICE_TEST_CHECKLIST.md`.
- Two physical phones, camera and photo picker, notifications, background behaviour, offline/airplane behaviour on hardware.
- Large accessibility text sizes on every screen (checked on some; the gallery runs past the left margin and Milo's bubble
  covers Milo on the Health step at the largest size). iPhone SE layout.
- The **full UI regression suite was not run on this build.** Four tests fail on pristine `main` too; their causes were
  analysed from the code and are in `docs/PHASE6_COORDINATION.md` (three are stale or flaky tests; one needs a run).
- Google, phone-SMS and Apple sign-in, hosted Supabase, push notifications, Storage uploads.

## Known issues you will probably notice

- A circle's achievement celebration may not appear on the first device of the member whose own days did not trigger it,
  although the achievement exists (it appeared on a fresh device); cause not found.
- Circle chat and circle photos stay on the device that made them; personal goals do not sync to a second device; the
  tutorial's "seen" flag is per device.
- A circle's shared target keeps its original size after a member leaves.
- Sample development data (labelled) appears in this build.
- The first launch after a restart can sit on the splash for a while.

## Security notes for the alpha

- The phone talks to your Mac over **plain HTTP on your home Wi-Fi**: the sign-in token and your data are not encrypted in
  transit. Do not use a password you care about, and do not run this on a network you do not trust. The app only accepts HTTP
  for private-network addresses in development builds; production builds require HTTPS.
- The local publishable key is only valid for the stack on your Mac. Never put a service-role key anywhere in the app or repo.
- Nothing in this repo has been pushed or merged into `main`.


## Hosted mode (applied 2026-12-02 with the owner's approval)

The owner approved applying the migrations to the hosted Supabase project **`init`** (ref `gsrjkyklwiviisdonncn`, region us-east-1; the CLI labels it
"production"). What was done, in order:
1. Read the remote migration history: `0001`-`0014` applied, nothing remote-only.
2. `scripts/deploy-backend.sh` dry run: the 42 schema contract tests passed and exactly 14 migrations were pending (`0015`-`0021`, `0023`-`0025`, `0027`-`0030`;
   `0022` is intentionally absent). No `drop table`/`drop column`/`truncate`: only replaced policies and a replaced trigger.
3. A schema dump and a data dump were taken first and kept outside the repository (the database held one account and its presence/focus rows).
4. `scripts/deploy-backend.sh --apply`: all 14 applied, exit 0; remote history is now `0001`-`0030`, none pending.
5. Verified from a fresh schema dump of the hosted project: every new function and table is present, all 50 `public` tables have RLS, no
   `SECURITY DEFINER` function lacks a fixed `search_path`; anonymous reads of `profiles` are refused (401); the auth health endpoint answers.
   The hosted auth settings allow email sign-up with **no email confirmation** (`mailer_autoconfirm`), so a new account gets a session immediately.
6. `Config/Secrets.Development.xcconfig` (gitignored) now holds `https://gsrjkyklwiviisdonncn.supabase.co`, the **publishable** key and the sync flags.

Consequences:
- The phone no longer needs your Mac: any network works, over HTTPS. The local backend (`scripts/alpha-backend.sh`) is only for offline work and can stay stopped.
- Anything you do in the app now writes to the hosted project, including accounts, circles and messages. There is no staging copy.
- Google sign-in is enabled on the server but the app has no Google client ids, so use email. Phone sign-in needs an SMS provider and is off.
- Not done on the hosted project: Apple token revocation, cleanup of deleted circles' image files (documented blockers), Realtime, Storage uploads, backups beyond Supabase's own.
- NOT verified against the hosted project: sign-up and the real flows. No test account was created there (it would add a real user and may send mail). The hosted schema was verified
  by dump and by anonymous probes only; the full two-account checks ran against local stacks.
- To go back to the Mac backend: `scripts/alpha-backend.sh start`, then `INIT_DEVELOPMENT_TEAM=<your team id> scripts/alpha-backend.sh xcconfig --force`, `make generate`, redeploy.
