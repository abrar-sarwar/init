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
  this version doesn't know is skipped instead of discarding the whole arrangement. The same goes for a goal id it
  can't read; a field of the wrong shape falls back to its default. A section that was never placed goes where the
  default order puts it. `LocalDashboardStore` reads each account's entry on its own, so one unreadable entry is
  dropped without taking the other accounts' layouts with it.
- **Only the lower part of Today moves.** The date, Milo, the focus timer, the week and the quick actions stay at the
  top. The reorderable sections, in their default order (the order Today already had), are: today's commitments,
  dashboard tiles, a friend with a similar goal, challenges with friends, circle progress, recent activity, the
  weekly recap, and the challenges the person joined.
- **What waits on the person can't be hidden.** Today's commitments can't be hidden at all. Circle commitments and
  challenge invitations waiting for an answer stay visible when their section is hidden, because Notifications
  doesn't list challenge invitations. The "Weight history" link isn't a tile, so it stays when the tiles are hidden.
- **The stored layout is read before the goals**, so a hidden section never shows for a moment and stays hidden
  when the goals can't be loaded. The sections are drawn only once the layout is known. On later loads the layout,
  the tiles and the goals are applied together.
- **The editor can't save before it has loaded.** Done and Restore are disabled until then, and `save()` does
  nothing, so the saved layout can't be overwritten with defaults.
- **Achievements and Milo aren't customizable.** Milo stays at the top and achievements stay on Profile. This is a
  deliberate scope decision.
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
