# Development setup

## Requirements

| Tool | Version | Notes |
|---|---|---|
| macOS | 15+ | Developed on macOS 27 |
| Xcode | 16+ (iOS 18 SDK) | Required to build/run the iOS app, previews, SwiftData, SwiftLint |
| XcodeGen | 2.49+ | `brew install xcodegen` |
| SwiftFormat | 0.64+ | `brew install swiftformat` |
| SwiftLint | 0.65+ | `brew install swiftlint` (bottle installs without sudo; verified 0.65.1 with Xcode 27.2 present) |

`make bootstrap` installs the Homebrew tools from `Brewfile`.

## First run

1. `make generate` — creates `InIt.xcodeproj` from `project.yml`. The project file is gitignored;
   never edit it by hand, change `project.yml` and regenerate.
2. Open `InIt.xcodeproj`, pick the **InIt-Development** scheme and an iPhone simulator, run.
3. Without backend configuration the app boots in **offline fixture mode**: sample goals, circles
   and a profile from `DevelopmentFixtures`, and Profile shows a "Development" card with build info.

## Build configurations

| Configuration | xcconfig | Bundle ID | Compilation condition |
|---|---|---|---|
| Debug-Development | `Config/Development.xcconfig` | `com.initapp.ios.dev` | `DEBUG`, `DEVELOPMENT` |
| Release-Development | `Config/Development.xcconfig` | `com.initapp.ios.dev` | `DEVELOPMENT` |
| Debug-Production | `Config/Production.xcconfig` | `com.initapp.ios` | `DEBUG`, `PRODUCTION` |
| Release-Production | `Config/Production.xcconfig` | `com.initapp.ios` | `PRODUCTION` |

Schemes: `InIt-Development` (runs Debug-Development, tests unit + UI) and `InIt-Production`.

## Connecting Supabase (optional, local only)

Sign-in uses Supabase as soon as a URL and anon key are configured. **Profiles stay on the device**
until `SUPABASE_PROFILE_SYNC = YES` is set (in `Secrets.*.xcconfig`), and that must only happen
after `supabase/migrations/0005_profile_sync.sql` has been applied to the project. Without the
migration the server answers the profile read with 400 and the username check with 404, so every
signed-in account is sent back into onboarding and cannot get past the name step.

```bash
cp Config/Secrets.example.xcconfig Config/Secrets.Development.xcconfig
# edit: SUPABASE_URL (note the $() trick for //), SUPABASE_ANON_KEY (anon/publishable ONLY), DEVELOPMENT_TEAM
make generate
```

The secrets file is gitignored and `#include?`-ed by `Development.xcconfig`. Production builds
require a backend and refuse to start without one.

## Enabling Google sign-in (one-time, free)

Until these are set, the Google button shows "isn't set up for this build yet" and email works.

1. **Google Cloud Console** → create or pick a project → *APIs & Services → OAuth consent screen*:
   External, app name "InIt", your support email. Scopes: the defaults (email, profile, openid).
   Add your Google account as a test user while the app is in Testing.
2. *APIs & Services → Credentials → Create credentials → OAuth client ID*, twice:
   - **iOS** client: bundle id `com.initapp.ios.dev` (development). Note the **Client ID** and the
     **iOS URL scheme** (the reversed client id). Create a second iOS client for `com.initapp.ios`
     when production is needed.
   - **Web application** client: add the authorized redirect URI
     `https://<your-project-ref>.supabase.co/auth/v1/callback`. Note its **Client ID** and **Client secret**.
3. **Supabase dashboard** → *Authentication → Providers → Google*: enable; paste the **Web** client id
   and secret; in *Authorized Client IDs* add the **iOS** client id as well. Leave "Skip nonce
   checks" off (the app sends a nonce).
4. **This repo**, in `Config/Secrets.Development.xcconfig` (gitignored):
   ```
   GOOGLE_IOS_CLIENT_ID = <iOS client id>.apps.googleusercontent.com
   GOOGLE_REVERSED_CLIENT_ID = com.googleusercontent.apps.<iOS client id prefix>
   GOOGLE_WEB_CLIENT_ID = <Web client id>.apps.googleusercontent.com
   ```
   plus `SUPABASE_URL` and `SUPABASE_ANON_KEY`. Then `make generate` and run.

The Web client **secret** goes only into the Supabase dashboard. It must never be put in this repo
or the app. No Apple Developer membership is needed for simulator or personal-device testing.

## Commands

```bash
make help            # list targets
make build           # xcodebuild for the simulator (SIMULATOR="iPhone 16" by default)
make test            # app unit + UI tests on the simulator
make package-test    # Swift package tests (works with Command Line Tools only)
make lint            # swiftlint (when installed, summary only) then swiftformat --lint
make format          # apply SwiftFormat
```

## Working without Xcode

`scripts/package-test.sh` detects a Command-Line-Tools-only machine, selects a macOS 26.x SDK
(where SwiftUI property wrappers are not macros) and passes the Swift Testing plugin path. This is
how Phase 00 was verified. The iOS app target itself cannot be built or run without Xcode.

## Troubleshooting

- *"external macro implementation type 'SwiftUIMacros…' could not be found"* — you are compiling
  with the Command Line Tools against the newest SDK. Use `make package-test` or install Xcode.
- *SwiftLint not found* — `brew install swiftlint` (needs a full Xcode install); `make lint` skips it with a warning when absent.
- *`make lint` prints a SwiftLint violation table but passes* — intended for now. Baseline at the device-readiness
  check (SwiftLint 0.65.1): 2,771 violations (116 errors), 2,034 of them the opt-in `multiline_arguments` rule, which
  disagrees with SwiftFormat's output. `make lint` reports the summary without failing on it; SwiftFormat still fails
  on any formatting difference. Eight `no_service_role_key` errors are false positives: the key detector and its tests
  must name `sb_secret_` and `service_role` to refuse them. Lint policy files are not changed by agents; a human decides
  whether to retune the rules or burn the baseline down.
- *Installing on an iPhone* — see `docs/DEVICE_INSTALL.md`.
- *Production build shows "InIt can't start"* — expected when `SUPABASE_URL`/`SUPABASE_ANON_KEY`
  are empty. This is intentional.
