# ADR 0039: Personal goals and check-ins have an owner-only server copy

- Status: Proposed (friends beta). Client code is in; migration 0041 is not applied to the hosted project.
- Numbering: 0038 is the AI branch's; beta migrations start at 0041 (0032 notifications, 0033 stabilize/settings,
  0040 AI fix).

## Context
The friends-beta storage audit (`docs/FRIENDS_BETA.md`) found that goals, every check-in, streaks and completions
existed only in `goals.json` on the phone. The server's `goals` / `progress_entries` tables (0001) were never wired.
Deleting the app, a new phone or a second device lost everything. The beta's success criterion is that a friend
uses InIt independently, which includes reinstalling without losing progress.

Mapping `Goal` onto the 0001 columns would lag the model. Since 0001, `Goal` has gained objectives, tracking
policies, `countsOncePerDay`, `targetSince` and more. A partial mapping would silently drop fields on restore.

## Decision
- **The phone stays the working copy.** `LocalGoalRepository` is unchanged for every screen: offline-first, ids
  made on the device.
- **Each goal and each check-in is copied whole**, as the app's own JSON, into `personal_goal_documents` /
  `personal_progress_documents` (migration 0041). Only the owner can read or write the rows (RLS on `auth.uid()`).
  They are never shared. Social features keep using goal signals, commitments and circles.
- **HealthKit readings are never sent.** This is enforced three ways: the repository doesn't report them, the
  Supabase client filters them, and a check constraint rejects them. A new phone reads them from Health again.
- **Outbox and engine (`GoalSyncEngine`).** Every saved change goes into a per-account outbox on disk, and the
  outbox is pushed with idempotent upserts. A failure backs off: 30 s, doubling up to 1 h. Foreground and pull-to-
  refresh retry sooner. On activation the engine pulls the server copy, merges it, and queues anything the server
  is missing, so goals made before sync was on get uploaded. The pull is repeated at most every 10 minutes when
  the app returns to the front.
- **Conflicts:** a change still waiting on this phone wins over the server copy. Otherwise the server copy wins.
  Deletions are tombstones (`deleted = true`), so they reach the other phones.
- **Behind a flag:** `SUPABASE_GOAL_SYNC` (default NO). Turn it on only after 0041 is applied.

## Consequences
- Reinstalling or signing in on a second phone restores goals and manual, timer, location and motion check-ins.
  Health-derived progress comes back once Health is read on that phone.
- Last-writer-wins per goal. Two phones editing the same goal offline keep the one that syncs last. That's
  acceptable for a single person's own goals in a beta.
- The 0001 `goals` / `progress_entries` tables stay unused by this path. Retiring or adopting them is a later decision.
- Not covered yet: dashboard layout, focus history, nutrition and weight records, Milo's private look pieces,
  and profile photos (see `docs/FRIENDS_BETA.md`, known issues).
