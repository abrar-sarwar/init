# ADR 0008: Themes are Codable data resolved through the environment

**Status:** Accepted · 2026-11-29

## Context
Branding is provisional and users will eventually customise themes. Views must not change when
colors do.

## Decision
`Theme` = id + name + light/dark `Palette`; `Palette` holds semantic `ColorValue`s (RGBA doubles,
Codable). `.theme(_:)` installs a theme at the root and resolves `ResolvedColors` for the current
`colorScheme`; views read `@Environment(\.colors).<role>`. Typography uses system text styles.
Motion helpers accept `reduceMotion`.

## Consequences
- Rebrand = new `Palette` values. User themes = persisted `Theme` JSON.
- Asset-catalog colors are limited to `AccentColor`/app icon (system surfaces).
