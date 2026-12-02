> **Internal alpha: start with `docs/ALPHA_INSTALL.md`** (current, exact, uses a backend on your Mac). This longer guide is the
> reference for signing, hosted Supabase and Google Sign-In. Parts of it predate the final build: the migration list is now
> `0001`-`0029` (not `0001`-`0020`), phone sign-in by SMS code **exists** in the app (it needs a real SMS provider, so it is not
> testable on the local backend), server-side account deletion **exists** (`delete_my_account`, migration 0025; Apple token
> revocation and cleanup of circle image files are not built), and the app accepts plain HTTP to a private-network address in
> development builds (so a phone can use a backend on the Mac).

# Installing InIt on a real iPhone

The single authoritative guide from a clean checkout to the app running on the owner's iPhone through
Xcode. `docs/DEPLOYMENT.md` is the short operations note for repeat installs and points here for setup;
`docs/DEVELOPMENT_SETUP.md` covers simulator development; `docs/DEVICE_TEST_CHECKLIST.md` is what to test
once it runs.

Status tags used on every step:

- **[verified here]** was run or read on the preparation machine (Xcode 27.2, XcodeGen 2.49, SwiftLint 0.65.1)
  on the release-candidate tree. It says nothing about the owner's phone or accounts.
- **[owner action]** only the owner can do it (accounts, dashboards, the phone). Nothing in it has been done or
  checked by an agent.

Nothing in this guide was verified on hardware. No build of this tree has been installed on a phone by the
agent that wrote it.

## 0. One-glance command order

```bash
brew install xcodegen swiftformat swiftlint        # once (make bootstrap does the same)
cp Config/Secrets.example.xcconfig Config/Secrets.Development.xcconfig   # then edit it (section 3)
scripts/device-preflight.sh                        # read-only PASS/FAIL list (section 9)
scripts/deploy-iphone.sh                           # tests, Release build, install, launch
```

Or do the last step by hand in Xcode (section 5). Either way the build is **Release-Development**.

This is a **development build for the owner's own device** (environment development: sample data, Developer Tools). It is
never for TestFlight or the App Store. The script and Xcode's Run use `build`; the `InIt-Development` scheme's **archive**
action uses the Debug configuration (not valid for distribution), and a development-environment build that is archived
refuses to start (`InItBuildAction` is the Xcode `ACTION`, `install` for an archive; see `ConfigurationError.developmentBuildArchived`).
Distribution is the `InIt-Production` scheme.

## 1. Prerequisites

| Need | Detail | Status |
|---|---|---|
| Mac with Xcode 16 or newer | The project targets the iOS 18 SDK (`xcodeVersion: 16.0`). The preparation machine has Xcode 27.2 and builds for a generic iOS device with it (section 8). The Xcode on the owner's Mac was not checked. | verified here (27.2); owner action to confirm theirs |
| iPhone on iOS 18.0 or newer | `IPHONEOS_DEPLOYMENT_TARGET = 18.0`, iPhone only (`TARGETED_DEVICE_FAMILY = 1`). Apple Watch is not required by the app; a watch only matters for the Health tests. | owner action |
| XcodeGen | `brew install xcodegen`. The `.xcodeproj` is generated and gitignored. | verified here (2.49.0) |
| Apple ID signed in to Xcode | Xcode > Settings > Accounts. A free Apple ID works for a personal team (see section 4 for limits). | owner action |
| Developer Mode on the phone | Settings > Privacy & Security > Developer Mode > On, then restart. The switch only appears after the phone has been connected to Xcode once. | owner action |
| Trust the Mac | Cable in, unlock the phone, tap Trust and enter the passcode. | owner action |
| A Supabase project (optional for a first look) | Without one a **Release** build refuses to start (section 6). A Debug build falls back to offline fixtures, but Debug does not run on the phone reliably (section 5). | owner action |

## 2. Clean checkout to generated project

```bash
git clone <repo> && cd init
make bootstrap        # Homebrew: xcodegen, swiftformat, swiftlint. Never sudo.
make generate         # xcodegen generate --spec project.yml  -> InIt.xcodeproj
```

`make generate` [verified here]. `InIt.xcodeproj` and `App/InIt/Info.plist` are generated; edit `project.yml`
and regenerate, never the project by hand. Swift packages (supabase-swift, GoogleSignIn-iOS) resolve on the
first Xcode open or build and need network access.

## 3. `Config/Secrets.Development.xcconfig`

The Release-Development and Debug-Development configurations include `Config/Development.xcconfig`, which does
`#include? "Secrets.Development.xcconfig"`. The file is gitignored (`Config/Secrets*.xcconfig`; `git check-ignore`
confirms it [verified here]). Start from the template and use placeholders until you have real values:

```
SUPABASE_URL = https:/$()/YOUR-PROJECT-REF.supabase.co     # keep the $() trick: xcconfig treats // as a comment
SUPABASE_ANON_KEY = sb_publishable_REPLACE_ME              # publishable/anon key ONLY
SUPABASE_PROFILE_SYNC = NO                                 # YES only after migration 0005 is applied
SUPABASE_FRIENDS_SYNC = NO                                 # YES only after the friendship migrations are applied
DEVELOPMENT_TEAM = ABCDE12345                              # your 10-character team id (section 4)
GOOGLE_IOS_CLIENT_ID = 1234567890-abcdefg.apps.googleusercontent.com
GOOGLE_REVERSED_CLIENT_ID = com.googleusercontent.apps.1234567890-abcdefg
GOOGLE_WEB_CLIENT_ID = 1234567890-hijklmn.apps.googleusercontent.com
```

What the project actually reads (from `project.yml` and `Config/*.xcconfig` [verified here]):

| Key | Becomes | Used for |
|---|---|---|
| `SUPABASE_URL` | Info.plist `InItSupabaseURL` | backend base URL; must be HTTPS outside Development (plain HTTP only for local-network addresses) |
| `SUPABASE_ANON_KEY` | `InItSupabaseAnonKey` | client key; the loader refuses `sb_secret_` keys and JWTs whose role is not `anon` |
| `SUPABASE_PROFILE_SYNC` / `SUPABASE_FRIENDS_SYNC` | `InItSupabaseProfileSync` / `...FriendsSync` | server profile and friends features; leave `NO` until migrations are applied |
| `GOOGLE_IOS_CLIENT_ID` | `GIDClientID` | Google Sign-In client |
| `GOOGLE_WEB_CLIENT_ID` | `GIDServerClientID` | server (web) client id passed to the SDK; optional |
| `GOOGLE_REVERSED_CLIENT_ID` | `CFBundleURLTypes` scheme | the URL scheme Google redirects back to; the default `com.googleusercontent.apps.unconfigured` is deliberately inert |
| `DEVELOPMENT_TEAM` | signing | see section 4 |

Rules: only the anon/publishable key; never the service-role or `sb_secret_` key, never the Google web client
**secret** (that goes only into the Supabase dashboard). No credential belongs in `project.yml`, source, plists,
docs or tests. After editing the file run `make generate`. [owner action: creating the file with real values.]

## 4. Signing, bundle identifier, capabilities

**Team id.** Put `DEVELOPMENT_TEAM` in `Config/Secrets.Development.xcconfig` (gitignored) so it is never committed.
Find it in Xcode > Settings > Accounts > your team > (Team ID column), or in the Apple Developer account page. The
alternative, picking the team in Xcode's Signing & Capabilities tab, writes it into the generated project, which is
gitignored and lost on the next `make generate`. [owner action]

**Signing style.** `CODE_SIGN_STYLE = Automatic` (`Config/Shared.xcconfig`) [verified here]. Xcode creates the
development certificate and provisioning profile on first build; `deploy-iphone.sh` passes
`-allowProvisioningUpdates` for that.

**Bundle identifier.** Development configurations use `com.initapp.ios.dev` (`com.initapp.ios` + suffix `.dev`)
and the display name "InIt Dev" [verified here via `xcodebuild -showBuildSettings`]. Production configurations use
`com.initapp.ios`. Bundle ids are globally unique per team: if Apple reports that `com.initapp.ios.dev` is not
available to your team, change `bundleIdPrefix`/`INIT_BUNDLE_ID_SUFFIX` consistently:

1. Pick a unique id, for example `com.<yourname>.init.dev`.
2. In `Config/Development.xcconfig` change `PRODUCT_BUNDLE_IDENTIFIER` (a local, uncommitted change is fine for a
   personal install; do not push it without agreement).
3. Create the **Google iOS OAuth client** for that exact bundle id (section 7) and update `scripts/deploy-iphone.sh`'s
   `BID` if you use the script (it launches by bundle id).
4. `make generate`.

Changing the bundle id on an install gives a fresh app with no data; installing over the same id keeps data.

**Entitlements and Info.plist capabilities, exactly as in the tree** [verified here by reading
`App/InIt/InIt.entitlements` and `project.yml`; generated Info.plist checked after `make generate`]:

| Item | Present | Needs | Free Apple ID (Personal Team) | Paid Developer Program |
|---|---|---|---|---|
| `com.apple.developer.healthkit = true` | yes (the only entitlement) | HealthKit capability on the App ID | Reported by Apple documentation to be available to personal teams; **not confirmed here, owner action: check that signing succeeds** | yes |
| HealthKit clinical records, background delivery (`...healthkit.background-delivery`) | no | would need the capability | n/a | n/a. The app uses `HKObserverQuery` only while it is running and does not enable background delivery (see TRACKING.md). |
| Sign in with Apple | no | capability | n/a | App Store rule may require it before public release (ADR 0009 release gate); not needed for a personal install |
| Push notifications (`aps-environment`) | no. No `registerForRemoteNotifications` in the code | would need a paid account | n/a | n/a. All notifications are **local** (`UNUserNotificationCenter`: goal reminders, Wrapped-ready); they need only the runtime permission prompt, no entitlement |
| Associated Domains | no | paid account | n/a | n/a. Auth uses Google's custom-scheme redirect and email/password; no universal links |
| Background modes (`UIBackgroundModes`) | no | | n/a | n/a. Always-on location is intentionally not requested |
| Camera, photos, contacts, location when-in-use, Health read | usage strings only | runtime prompts, no entitlement | works | works |

Free-account limits that matter: profiles expire after **7 days** (re-run the install to refresh), at most three
apps per device and a small number of App IDs per week. These are Apple rules and not verified here.

## 5. Build and install

Use **Release**, not Debug.

Why: the deploy work recorded a crash of Debug builds on a physical iPhone, a stack overflow on the 1 MB main-thread
stack when SwiftUI evaluated a very large `body` unoptimised (commits `8156b42` and `87ba04a` split `TodayView` and
Profile settings and changed the deploy to Release). Debug has no inlining or stack-frame optimisation, so big view
bodies use far more stack. The two large views were split, but no Debug run on a phone has been repeated to prove the
headroom, so Release remains the rule. Release-Development is also what runs without simulator-only code (section 10).

In Xcode:

1. `open InIt.xcodeproj`, scheme **InIt-Development**.
2. Product > Scheme > Edit Scheme > Run > Info > Build Configuration: **Release-Development**.
3. Choose your iPhone as the destination, Signing & Capabilities should show your team and no red errors, press Run.
4. First launch: on the phone, Settings > General > VPN & Device Management > your Apple ID > Trust, then open the app.

Or: `scripts/deploy-iphone.sh [--skip-tests] [UDID]` (runs package tests, generates, builds
`-configuration Release-Development` for the connected device with `-allowProvisioningUpdates`, installs over the
existing app so data is kept, then launches). The build number is the git commit count. [owner action: run it; the
script was read, `bash -n`-checked and the same build was compiled unsigned for a generic device here, but it was
not run against a phone.]

## 6. What happens with and without a backend (Release-Development)

Verified by reading `AppContainer.bootstrap`:

| Secrets | Release-Development result |
|---|---|
| URL and key set | normal backend-connected app (environment `development`) |
| Empty or missing | **"InIt can't start"** screen. The offline-fixture fallback is `#if DEBUG` only. |
| Key looks privileged (`sb_secret_`, non-anon JWT role) | refuses to start in every configuration |

So for a first look at the phone without a backend, supply a real project URL and key (even an empty project).
Note: because `environment` is `development`, the app still seeds sample development data (sample circles,
challenges, clips, messages, profiles) into its local stores in Release-Development. The Developer Tools sheet is
hidden (it requires `DEBUG`), but the sample content is labelled development data, not hidden. A `Release-Production`
build seeds nothing but requires a backend and uses bundle id `com.initapp.ios`.

## 7. Supabase checklist (owner action, nothing applied by an agent)

No agent applied anything to a hosted project, and no deploy script was run against hosted infrastructure.
`scripts/deploy-backend.sh` defaults to the project ref recorded in `docs/DEPLOYMENT.md`; override with
`SUPABASE_PROJECT_REF`. Applying migrations is a deploy and needs the owner's explicit approval (SECURITY.md).

- [ ] **Create or choose the project** in the Supabase dashboard. Record the project URL and the **publishable/anon**
      key (Project Settings > API). Do not copy the service-role key anywhere.
- [ ] **Install the CLI** and link: `brew install supabase/tap/supabase`, `supabase login`,
      `supabase link --project-ref <ref>` (asks for the database password; keep it only in the CLI keychain).
- [ ] **Migrations.** This tree contains `0001` to `0020` in `supabase/migrations/` (the brief that produced this guide
      mentioned `0021`-`0025`; they are not in this release candidate). Dry run first: `scripts/deploy-backend.sh`
      (runs the schema contract tests, then `supabase db push --dry-run`). Apply with `scripts/deploy-backend.sh --apply`
      only after reading the dry run. Order matters and they apply in filename order.
      - The hosted project recorded in `docs/DEPLOYMENT.md` had `0001`-`0014`. `0015`-`0020` then follow in order and a plain
        `supabase db push` is enough.
      - `--include-all` caveat: `0015_circle_identity.sql` was reserved while `0016`+ were developed elsewhere. If any
        migration above 0015 was applied to a database **before** 0015, a plain push refuses to apply 0015 because it is
        older than the latest applied version; then use `supabase db push --include-all`, after checking 0015 does not
        touch objects 0016+ replace (`circle_members`, circle helpers). Never renumber an applied migration.
      - Not applied anywhere by this work; the SQL tests (`supabase/tests`, `scripts/db-test.sh`) run against a local
        throwaway Postgres only.
- [ ] **Auth providers** (Authentication > Providers):
      - Email: enabled. Decide on "Confirm email": the app has **no** deep link or URL scheme for the confirmation
        email (the only registered scheme is Google's), so with confirmation on, a new account must tap the link in a
        mail client (it opens in a browser) and then sign in in the app. For an owner-only test, switching confirmation
        off is the lower-friction option; that is a project setting, not a repo change.
      - Phone (SMS): the app has **no phone sign-in flow** (no OTP code path). A phone number only matters for opt-in
        contact discovery (migration 0013 reads `auth.users.phone` when confirmed). Do not enable phone auth expecting an
        app screen for it; the test checklist marks phone SMS as not applicable to this build.
      - Google: enabled with the **web** client id and secret; add the **iOS** client id under Authorized Client IDs;
        leave "Skip nonce checks" off (the app sends a nonce).
      - Apple: not implemented in this build (no code, no entitlement). Do not enable it for the app yet.
- [ ] **URL configuration** (Authentication > URL Configuration): Site URL and redirect URLs are only used by the
      email-confirmation and password-reset links. The app does not handle them in-app, so there is nothing to add for
      the app itself; set the Site URL to something you control so confirmation links do not point at localhost.
- [ ] **Storage bucket `circle-avatars`:** migration `0015` inserts the private bucket (2 MB, JPEG/PNG) and its
      policies, so applying 0015 creates it; confirm it exists under Storage after the push. Note: at this commit
      `InItSupabase` contains no Storage client call (`grep` for `storage` and `circle-avatars` finds none outside Core
      comments), so circle pictures are **stored on the device**, not uploaded to this bucket, in this build. The
      checklist's "upload" row therefore tests the on-device pipeline; do not expect an object in the bucket.
- [ ] **Realtime publication:** none of the migrations add tables to `supabase_realtime` and the code has no Realtime
      channel (presence and chat are polled RPCs, per `docs/DEPLOYMENT.md`). Nothing to enable.
- [ ] **Account deletion:** server-side deletion is not implemented (`SupabaseAuthRepository.deleteAccount` throws
      "not available yet"). Do not expect the Auth user to disappear; see the checklist.
- [ ] **Put into the xcconfig:** URL, publishable key, and flip `SUPABASE_PROFILE_SYNC = YES` once 0005 is applied and
      `SUPABASE_FRIENDS_SYNC = YES` once the friendship migrations (0007/0008) are applied, then `make generate`.

## 8. Google Sign-In (owner action)

1. Google Cloud Console > APIs & Services > OAuth consent screen: External, add yourself as a test user.
2. Credentials > **iOS** OAuth client, bundle id exactly the one you install (`com.initapp.ios.dev` by default). Copy its
   client id and its **iOS URL scheme** (the reversed id) into `GOOGLE_IOS_CLIENT_ID` and `GOOGLE_REVERSED_CLIENT_ID`.
3. Credentials > **Web** client with redirect URI `https://<ref>.supabase.co/auth/v1/callback`; its id is
   `GOOGLE_WEB_CLIENT_ID`; its id and secret go into Supabase (section 7), never into this repo.
4. `make generate`. Verify in the generated `App/InIt/Info.plist` that `GIDClientID` is your id and
   `CFBundleURLTypes` contains the reversed id (for example `/usr/libexec/PlistBuddy -c 'Print :CFBundleURLTypes' App/InIt/Info.plist`).
   The reversed id must be exactly `com.googleusercontent.apps.` plus the client id without `.apps.googleusercontent.com`;
   `scripts/device-preflight.sh` checks this. A mismatch means the Google sheet cannot return to the app.
5. On the phone the Google button either shows "isn't set up for this build yet" (empty id) or opens the Google sheet.

The real Google flow has never been run by an agent or in UI tests (ADR 0009: it needs real client ids and a device).

## 9. `scripts/device-preflight.sh`

Read-only; no network; never prints secret values or the device name. Checks, with PASS / WARN / FAIL lines and a final
`Result:` line (exit 1 on any FAIL):

- Xcode present and 16 or newer; XcodeGen present
- `Config/Secrets.Development.xcconfig` exists, is gitignored, URL/key/team are present and not the template values,
  the key is not secret-shaped, Google ids agree with the reversed scheme (warnings if Google is simply unset)
- `SUPABASE_PROFILE_SYNC` reminder
- no secret-shaped strings in tracked files (a pattern check, not a guarantee)
- an iPhone available through `xcrun devicectl list devices` (falls back to `xcrun xctrace list devices`)
- a Developer Mode reminder (cannot be read reliably from the Mac, so it is always a WARN)

`scripts/device-preflight.sh [alternate-secrets-path]`. It does not replace the owner reading the Xcode signing pane.

## 10. Configuration facts for the device (audit results)

[verified here] unless marked.

- **Release-Development:** `-O`, whole-module, `ENABLE_TESTABILITY = NO`, `STRIP_INSTALLED_PRODUCT = YES`, no `DEBUG`
  condition (`SWIFT_ACTIVE_COMPILATION_CONDITIONS` = `DEVELOPMENT` only). The package targets are built by the same
  configuration, so `#if DEBUG` code in packages is also out.
- **Compiled out of Release:** every `--ui-test-*` launch-argument hook in `AppContainer` and `AuthFlowView` (inside `#if DEBUG`
  or reached only from it), the sample-photo hook, the fake Google provider selection, the offline-fixture fallback, and the Developer
  Tools sheet. Three `--ui-test-local-backend` checks in `AppContainer.make` (contact book, goal reminders, Wrapped-ready scheduler) are
  not inside `#if DEBUG`. They are inert unless that launch argument is passed, which nothing does on a phone; flagged for
  a human, not changed because moving them is a behaviour change.
- **Still reachable in Release-Development:** development sample data seeded because `environment == .development` (section 6).
- **Info.plist usage strings** (health read, photo library, contacts, location when-in-use, camera): present. Camera is present (`NSCameraUsageDescription`: "Take a picture for your circle. Photos are cropped, resized and stripped of location data before they are saved."), matching the
  `UIImagePickerController` `.camera` use in `CircleCropView`. `NSHealthUpdateUsageDescription` is deliberately absent: the app
  never writes to Health (`toShare: []`). No microphone key: no recording code. No `NSLocationAlwaysAndWhenInUse...`.
  Notifications are a runtime prompt with no plist key.
- **`UIRequiredDeviceCapabilities`:** not set. Not required for iPhone and iOS 18; adding `healthkit` would only refuse installation on
  devices without it, so it was left out. Supported orientation: portrait only.
- **App Transport Security:** `NSAllowsLocalNetworking = true` only. Hosted Supabase is HTTPS; the configuration loader refuses plain
  HTTP outside Development.
- **`App/InIt/PrivacyInfo.xcprivacy`:** no tracking; collected types match docs/SECURITY.md; the only required-reason API declared is
  UserDefaults `CA92.1`. The code calls `UserDefaults.standard` (focus timer store, Milo saved ideas, friend repository defaults) and
  `FileManager.attributesOfItem` for file **size** only (not a declared category). It does not read file timestamps, disk space or
  system boot time in InIt's own sources (grep, excluding tests and fixtures). Supabase and Google Sign-In ship their own manifests.
  **Uncertain, for a human before any App Store submission:** the Fitness vs Health classification of derived step totals, the Contacts
  category for hashed matching, and whether Apple flags any API inside dependencies not covered by their manifests.
- **Secrets:** `Config/Secrets*.xcconfig` is gitignored (`git check-ignore -v` confirmed for `Secrets.Development.xcconfig` and
  `Secrets.xcconfig`); only `Secrets.example.xcconfig` is tracked. A pattern search of the tree (sb_secret_, JWT-shaped strings, AIza keys, GOCSPX,
  private-key headers, OAuth client ids) found no secret. The hosted project **ref** appears in `docs/DEPLOYMENT.md` and `scripts/deploy-backend.sh`
  (an identifier, not a credential). The strings `sb_secret_` and `service_role` appear only in the key detector and tests that refuse them.

## 11. What is intentionally not configured

| Not configured | Why |
|---|---|
| Sign in with Apple | Not built; needs a paid account. An App Store release gate (ADR 0009), not a personal-install need |
| Push notifications | Not used; reminders and "Wrapped ready" are local notifications |
| Always-on location, location background mode | Gym visits are detected only with the app running (privacy choice, TRACKING.md) |
| HealthKit background delivery | Not requested; no promise of instant background updates |
| Phone/SMS sign-in | No code path in this build |
| Associated Domains, universal links | Nothing uses them |
| Server account deletion | Not implemented (`deleteAccount` is unavailable by design until a privileged function exists) |
| Circle avatar upload to Storage | Schema exists (0015); the app stores pictures locally at this commit |
| Realtime | Presence/chat are polled RPCs |

## 12. Status summary

| Step | Status |
|---|---|
| `make generate` succeeds, Release-Development settings as listed | done on this machine / verified |
| Unsigned generic iOS device build of `InIt-Development` Release-Development compiles | see the exact command and result in the hand-off for this change; not a signed install |
| Camera usage string present in the built app's Info.plist | done / verified |
| SwiftLint installed and run | done / verified (baseline in DEVELOPMENT_SETUP.md) |
| Secrets file with real values, team id | owner action / unverified |
| Developer Mode, Trust, signing succeeds, install | owner action / unverified |
| Supabase project, migrations 0001-0020, providers, bucket | owner action / unverified |
| Google Cloud clients, Supabase Google provider | owner action / unverified |
| Anything on hardware (Health, camera, notifications) | owner action / unverified; follow `docs/DEVICE_TEST_CHECKLIST.md` |
