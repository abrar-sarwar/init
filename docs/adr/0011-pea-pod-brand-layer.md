# ADR 0011: The pea-pod brand layer is drawn in SwiftUI with system fonts and no new dependencies

**Status:** Accepted (branding and app icon remain provisional until the founder signs off) · 2026-11-30

## Context
The redesign needs an expressive mascot in sixteen states, shared pods, a new palette and a
custom tab bar. Hard rule 9 forbids new third-party dependencies without an ADR, and no commercial
fonts or animation runtimes are licensed.

## Decision
- **Milo is shapes, not assets.** `MiloAvatarView` draws a `MiloFigure` from `PeaBodyShape` and
  friends, posed by a renderer-independent `MiloPose` and moved by a `TimelineView`. `MiloAnimator`
  is a small state machine that plays `MiloReactionPlan` beats and settles. Reduce Motion gives
  still poses. A rig-based renderer can replace the drawing later by mapping the same `MiloPose`.
- **Milo's lines are rules, not a model.** `MiloInteractionEngine` and `MiloMoments` choose from
  written lines using the person's real state. They work offline, cost nothing per use, and are
  never presented as live AI (`MiloModelProvider.isLiveModel` says which is running).
- **Fonts ship with the system.** Headlines are SF Rounded heavy/black. Milo speaks in the same
  rounded face at semibold, set once in `Typography.script`. Two handwritten faces were tried
  first (Noteworthy Bold, then Chalkboard SE Bold) and dropped: they read as a novelty beside the
  rest of the type. Nothing is bundled or downloaded.
- **The palette is semantic.** `Palette` roles are filled per theme and checked for WCAG contrast
  in `BrandTokenTests`; feature code never names a colour.
- **The tab bar is ours.** `FloatingTabBar` sits over a `ZStack` of lazily created, kept-alive tabs.
  SwiftUI's `safeAreaInset` does not reach inside a navigation stack, so each tab's first screen
  applies `clearingFloatingTabBar()`, which sets the stack's bottom safe-area inset; every pushed
  screen inherits it. A screen with its own bottom bar (chat) uses `hidingFloatingTabBar()`.

## Consequences
- No dependency, licence or binary asset was added. The trade-off is hand-drawn animation with
  less polish than a rigged character.
- XCUITest does not classify the bar as `tabBars`; tests address tabs by `tab.<name>` identifiers.
- The production app icon is unchanged. Two concepts for review live in `docs/brand/`
  (`app-icon-concept-pod.png`, `app-icon-concept-face.png`), rendered by `AppIconConceptTests`
  from the app's own drawing code. Neither is in the asset catalog.
