# InIt

**We're in it together.**

InIt is a native iOS social progression platform: pursue personal goals alone or with friends and
communities, track progress automatically where you allow it and manually everywhere else, and get
encouragement from Milo, your AI companion. Not just fitness: education, hobbies, career, finance,
habit reduction, creative work and more.

This repository is in **Phase 00 — Project Foundation**. See [docs/DEVELOPMENT_PHASES.md](docs/DEVELOPMENT_PHASES.md).

## Quick start

```bash
make bootstrap        # Homebrew: xcodegen, swiftformat, swiftlint (SwiftLint needs full Xcode)
make generate         # project.yml -> InIt.xcodeproj (gitignored)
open InIt.xcodeproj   # choose the InIt-Development scheme, run on an iPhone simulator
```

Without a Supabase project the app runs in **offline fixture mode** with clearly labelled sample data.
To connect a backend, copy `Config/Secrets.example.xcconfig` to `Config/Secrets.Development.xcconfig`
and fill in the project URL and **anon/publishable** key only. See [docs/DEVELOPMENT_SETUP.md](docs/DEVELOPMENT_SETUP.md).

### Verify without Xcode

The domain, design system, features and composition layers live in a Swift package that also
builds for macOS, so the entire stack can be type-checked and tested with the Command Line Tools:

```bash
make package-test     # swift test for Packages/InItKit
make lint             # swiftformat --lint (+ swiftlint when installed)
```

## Layout

```
App/                 Thin iOS app target: @main, assets, app-level XCTest + XCUITest
Packages/InItKit/    All real code, as SwiftPM modules (see docs/ARCHITECTURE.md)
Config/              xcconfig per environment; Secrets.*.xcconfig are gitignored
docs/                Architecture, product requirements, phases, security, ADRs
project.yml          XcodeGen spec (source of truth for the Xcode project)
CLAUDE.md, AGENTS.md Persistent instructions for AI coding agents
```

## Principles

- The progression engine (`InItCore`) depends on Foundation only. No SwiftUI, Supabase, AI or sensors.
- Every external service sits behind a protocol with an in-memory implementation.
- No privileged credentials in the app, ever. Row-level security is the authorization boundary.
- Evidence classification is transparency, not judgement. Missing evidence is never dishonesty.
- Milo suggests; people decide.
