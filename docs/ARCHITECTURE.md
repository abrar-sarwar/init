# Architecture

## Shape

InIt is a thin iOS app target over a local Swift package, `InItKit`, organised as feature-based
MVVM with protocol-driven dependency injection.

```
┌──────────────────────────── App/InIt (iOS target) ────────────────────────────┐
│ InItApp.swift: @main → AppContainer.bootstrap() → RootTabView / failure view │
└───────────────────────────────────────┬───────────────────────────────────────┘
                                        │
┌─────────────────────── Packages/InItKit (SwiftPM) ────────────────────────────┐
│                                                                                │
│  InItComposition   composition root: picks concrete implementations           │
│        │                                                                       │
│        ├─▶ InItFeatures      Today · Explore · Milo · Circles · Profile (MVVM) │
│        │        ├─▶ InItDesignSystem   tokens, theme, components, Milo mascot │
│        │        └─▶ InItFixtures       labelled sample data, in-memory repos  │
│        ├─▶ InItSupabase      Supabase client factory + auth repository        │
│        ├─▶ InItPersistence   GoalCache protocol, in-memory + SwiftData impls  │
│        └─▶ InItConfiguration bundle → AppConfiguration, credential guards     │
│                                                                                │
│  InItCore          domain models · ProgressionEngine · repository protocols   │
│                    (Foundation only — no UI, network, AI or sensor imports)    │
└────────────────────────────────────────────────────────────────────────────────┘
```

## Layers and rules

| Layer | Module(s) | May import | Must not import |
|---|---|---|---|
| Domain | `InItCore` | Foundation | SwiftUI, SwiftData, Supabase, HealthKit, any AI SDK |
| Configuration | `InItConfiguration` | Foundation | everything else |
| Presentation | `InItDesignSystem`, `InItFeatures` | SwiftUI, Core, Fixtures (previews) | Supabase, SwiftData |
| Infrastructure | `InItPersistence`, `InItSupabase` | Core, Configuration, their frameworks | Features, DesignSystem |
| Composition | `InItComposition` | everything | — |

`InItCore` is the only module the future widget, App Intents and server-side code need to share.
Keeping it pure is a hard rule.

## Dependency injection

`AppDependencies` (in `InItFeatures`) is a plain `Sendable` struct of protocol existentials:
`GoalRepository`, `CircleRepository`, `ProfileRepository`, `AuthRepository`, `MiloGuidanceProviding`,
`DateProviding`, plus the `ProgressionEngine` value and `BuildInfo`. `AppContainer.make(configuration:)`
is the single place that chooses implementations. Views receive dependencies through their view
models; the same struct is also placed in the SwiftUI environment for deep descendants.
`AppDependencies.preview` provides fixture-backed dependencies for previews and tests.

## MVVM conventions

- One `@MainActor @Observable final class XViewModel` per screen, constructed with `AppDependencies`.
- View models expose `LoadState<Value>` (`idle / loading / loaded / failed`) and an async `load()`.
- Views are `@MainActor struct`s that own the view model via `@State` and call `load()` in `.task`.
- `RootTabView` owns all five view models so tab state survives switching.
- Screens use `Screen(title, tab:)` for consistent chrome and accessibility identifiers (`screen.<tab>`).

## Progression engine

`ProgressionEngine.snapshot(for:entries:asOf:)` produces a `ProgressSnapshot`: accumulated value in
the current cadence period, completion fraction (clamped) and raw ratio, streak for recurring goals,
and an evidence breakdown. `collective(_:)` aggregates snapshots for circles. Rules:

- entries before `goal.startDate` or after `now` are ignored;
- every `EvidenceClassification` has `progressWeight == 1`;
- a streak survives an unmet *current* period so it does not vanish at midnight.

## Configuration

Values flow `xcconfig → Info.plist → ConfigurationLoader → AppConfiguration`. Only public values
are allowed: environment name, Supabase URL and the anon/publishable key. `KeyInspector` refuses
keys with secret shape (`sb_secret_` prefix, or a JWT whose `role` is not `anon`). Production builds
without a backend fail to start; debug builds fall back to fixtures and record a warning.

## Design system

Themes are data (`Theme` → light/dark `Palette` of `ColorValue`), installed once with `.theme(_:)`.
Views read `@Environment(\.colors)` semantic roles, never literal colors. Typography uses system
text styles for Dynamic Type. `Motion` helpers take `reduceMotion`.

Milo is drawn in SwiftUI (`MiloAvatarView` → `MiloFigure`), posed by a renderer-independent
`MiloPose` and sequenced by `MiloAnimator`; a rig-based renderer can map the same poses later.
What he says comes from plain rules in `InItCore` (`MiloInteractionEngine`, `MiloMoments`), not a
model call. A circle is drawn as a `PodView` of its members' Milos; `PodLayout` is pure geometry
and `PodAssembler` (in `InItFeatures`) is the only place member looks are gathered, under the
privacy rules in ADR 0010. The shell is a `FloatingTabBar` over kept-alive tabs; see ADR 0011 for
how screens clear it.

## Testing

- Swift Testing suites in `Packages/InItKit/Tests` cover the engine, policies, repositories,
  configuration, design tokens, view models, persistence, Supabase client construction and bootstrap.
- `App/InItTests` (XCTest) holds app-host smoke tests; `App/InItUITests` drives the five tabs.
- `scripts/package-test.sh` runs the package suites with either Xcode or the Command Line Tools.

## Toolchain note

Some SwiftUI and SwiftData macros (`#Preview`, `@Entry`, `@Model`, and `@State` in the newest SDKs)
need plugins that ship only inside Xcode. The package therefore uses explicit `EnvironmentKey`s,
wraps `#Preview` in `#if os(iOS)`, and compiles the SwiftData cache for iOS only. See ADR 0007.
