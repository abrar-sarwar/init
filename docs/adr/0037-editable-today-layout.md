# ADR 0037: Today's layout is one per-account record on the device

- Status: Accepted (stabilization Phase 8)
- Numbering: 0033, 0034 and 0036 are taken by other active branches.

## Context
Edit Dashboard already let a person add, remove, reorder and reset the dashboard tiles, saved per account in
`DashboardConfiguration` (`LocalDashboardStore`). Phase 8 asks for more control over Today: reorder its sections, hide
irrelevant ones, restore the default and put chosen goals first, synced across devices "if the existing backend
supports it". It also asks that customization never be required and that Today not turn into an analytics page.

## Decision
- **Extend the record that already exists.** `DashboardConfiguration` gains `sectionOrder`, `hiddenSections` and
  `priorityGoals`. There's no new store, protocol or table. It has a hand-written decoder: arrangements saved before
  this change (tiles and `isCustomized` only) decode to the default layout with their tiles intact. A tile or section
  this version doesn't know is skipped instead of discarding the whole arrangement. A section that was never placed
  goes where the default order puts it.
- **Only the lower part of Today moves.** The date, Milo, the focus timer, the week and the quick actions stay at the
  top. The reorderable sections are today's commitments, dashboard tiles, a friend with a similar goal, challenges,
  circle progress, recent activity and the weekly recap. Today's commitments can't be hidden. Circle commitments that
  are waiting on the person stay visible when circle progress is hidden.
- **Tiles keep following goals until they are touched.** `isCustomized` still applies only to the tiles. Changing the
  sections or the goals put first doesn't freeze the tiles. "Restore the default layout" is a draft change, saved with
  Done like any other edit.
- **Goals put first** are a stable partition. Chosen goals lead each group (to go, resting, done), and the rest keep
  their usual order. Progress and counting don't change.
- **Weight is a tile only on request.** `weightTrend` reads the weights the person already records (`healthRecords`).
  It's never suggested. It shows the latest value and a neutral 30-day change, and opens the existing weight page.
- **No cross-device sync.** The Supabase schema has no table for dashboard or layout preferences, and adding one
  would need a migration. The layout stays on the device, per account, and is wiped with the account's other local
  data.

## Consequences
- A new install or a second device starts with the default layout. That layout is coherent, so nothing is lost
  beyond the person's arrangement.
- Syncing later means one owner-only row per user holding this same Codable value. The decoder already tolerates
  older and newer shapes.
