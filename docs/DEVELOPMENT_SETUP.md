# Development setup

## Requirements

| Tool | Version | Notes |
|---|---|---|
| macOS | 15+ | Developed on macOS 27 |
| Xcode | 16+ (iOS 18 SDK) | Required to build/run the iOS app, previews, SwiftData, SwiftLint |
| XcodeGen | 2.49+ | `brew install xcodegen` |
| SwiftFormat | 0.64+ | `brew install swiftformat` |
| SwiftLint | 0.65+ | `brew install swiftlint` (formula requires full Xcode) |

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

```bash
cp Config/Secrets.example.xcconfig Config/Secrets.Development.xcconfig
# edit: SUPABASE_URL (note the $() trick for //), SUPABASE_ANON_KEY (anon/publishable ONLY), DEVELOPMENT_TEAM
make generate
```

The secrets file is gitignored and `#include?`-ed by `Development.xcconfig`. Production builds
require a backend and refuse to start without one.

## Commands

```bash
make help            # list targets
make build           # xcodebuild for the simulator (SIMULATOR="iPhone 16" by default)
make test            # app unit + UI tests on the simulator
make package-test    # Swift package tests (works with Command Line Tools only)
make lint            # swiftformat --lint, swiftlint when installed
make format          # apply SwiftFormat
```

## Working without Xcode

`scripts/package-test.sh` detects a Command-Line-Tools-only machine, selects a macOS 26.x SDK
(where SwiftUI property wrappers are not macros) and passes the Swift Testing plugin path. This is
how Phase 00 was verified. The iOS app target itself cannot be built or run without Xcode.

## Troubleshooting

- *"external macro implementation type 'SwiftUIMacros…' could not be found"* — you are compiling
  with the Command Line Tools against the newest SDK. Use `make package-test` or install Xcode.
- *SwiftLint not found* — the Homebrew formula needs Xcode; `make lint` skips it with a warning.
- *Production build shows "InIt can't start"* — expected when `SUPABASE_URL`/`SUPABASE_ANON_KEY`
  are empty. This is intentional.
