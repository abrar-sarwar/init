# ADR 0021: Automatic group contributions are derived on the device, one number per day, and sent only when they change

**Status:** Accepted · 2026-12-02 (no migration; nothing applied to a hosted database)

## Context
ADR 0017 gave group commitments a server contract (`record_commitment_contribution`: one summary per member per
commitment per local day) and said automatic contribution from Health data was "not built". This ADR connects the
device's tracking observations (`TrackingStore`, filled by `TrackingCoordinator`) to the commitments a member has chosen
to feed automatically, without widening what leaves the phone.

## Decision

### Derive on the device, send one day at a time
`GroupContributionPlanner` (InItCore, pure, Foundation only) turns a member's own `TrackingEvent`s for the linked source
into `PlannedContributionDay { day, value, completed }`. That triple is the whole payload (plus the commitment id and the
signed-in user); the existing `contribute` call sends exactly `challenge_ref, for_day, day_value, day_completed`. No raw
sample, sample id, source name, device, or instant finer than a day is part of any type that reaches the Supabase layer
(pinned by `GroupContributionPrivacyTests` and the existing "nothing in InItSupabase mentions tracking events" guard).

### What a plan contains
- One day per member-local day inside the commitment window that has data. Missing data is never zero; a zero reading is
  not data. Nothing before the member's join day, after their exit day, in their future (device or commitment time zone),
  outside the commitment, on a paused day, or once the commitment is completed/ended.
- Rest days still carry real data (a rest day is "not expected", not "not welcome").
- Whole-day readings (`day-2026-12-01`, `night-...`) use the day they name; discrete observations (workouts) use the
  member's time zone *at the time of the observation* (`ContributionZoneEra`, recorded in the outbox), so a day measured in
  one zone stays on that day after the member travels. Day arithmetic never touches an instant, so DST days are 23 or 25
  hours long and still one day.
- Values are converted to the commitment's unit (km/mi from metres, minutes/hours from seconds, kcal); incompatible units
  are dropped, never coerced. Duplicate observations count once; a revised whole-day reading replaces, never adds.
  A day is clamped to the server's cap (ten times the larger of the daily and the member's own target).
- Personal-only (the commitment's class or the source's): a tick (`value = 0, completed = true`) on kept days only. A day
  that fell short sends nothing, so the group never learns a sub-target number about someone's body.
- Competitive: only with the member's ranking consent and a source `SharingPolicy` allows to be ranked. "At most" limits
  are never added up or ranked (`isLimit`; `GroupCommitment` has no limit concept yet, so the sync service passes `false`).
- Sharing detail (done-or-not vs the amount) is the server's to enforce when other members read: the day value is still sent
  so totals count it (ADR 0017: `commitment_total`).

### Consent is the link
A `GroupCommitmentTrackingLink` (owned by the creation flow, device-local, per user) is the member's choice to feed one
commitment from one source. No link, or a link with no source (by hand), sends nothing automatically.

### Precedence: automatic aggregate wins; manual is for linked-manual only
The server stores one number per (commitment, member, day). For a commitment linked to an automatic source, that number is
the planner's aggregate for the day; a manual amount would be overwritten at the next sync and could otherwise double count,
so the manual flow must check `GroupContributionPrecedence.allowsManual(link)` and the sync only runs when
`allowsAutomatic(link)`. A commitment linked by hand is never touched by the sync. Switching from automatic to manual purges
the outbox; days already on the server stay until the member overwrites them.

### Send only what changed, persist what the server acknowledged
`GroupContributionOutbox` (per user, in `GroupContributionOutboxStoring`; `LocalGroupContributionOutboxStore` on disk,
excluded from backup, `LocalDataWiping`) holds the last acknowledged value per day, the device's zone eras, and per
commitment a failure count/backoff and a suspension fingerprint. `GroupContributionSyncService` recomputes the plan from the
local store on every run and sends the diff (`GroupContributionPlanner.changes`). The queue is therefore the diff: a failed
send is simply not acknowledged, and recomputation after reconnecting is idempotent (the server key is
`commitment|user|day`).
- Failures back off exponentially (1, 2, 4 ... minutes, at most 6 hours); "Sync now" ignores the backoff.
- A refusal by the server (blocked, left, removed, consent withdrawn, closed) is terminal for that commitment until the
  member's standing changes (state, time zone, sharing, consent, target): no retry storm. The client cannot tell why the
  server refused (the RPC returns false), so any refusal suspends.
- Leaving, removal, completion or an ended commitment purges the outbox; the server keeps past contributions (ADR 0017).
- Revoked Health permission, a turned-off integration or sample-only data send nothing (never a zero); what was already sent
  stays. The state is a line in the existing tracking report notes. iOS never reveals whether read access was denied, so a
  revoked permission looks like "no new data".

### Revisions
Delayed Health sync may revise a day up or down. `record_commitment_contribution` (0016, hardened in 0019) already upserts on
`(challenge_id, user_id, day)` for the member's own row, subject to every 0019 check (joined, window open, day within the
commitment and not in the member's future, day cap, personal-only ticks, competitive consent). So **no migration is needed**
(the planned 0022 was not written). The client only revises a day sent earlier within seven days of the member's today
(`revisionWindowDays`); older never-sent days may still be sent late. The seven-day limit is therefore enforced on the device,
not the server: a hand-made client could revise older days of its own row while the commitment is open, which is the same
power a member already has through manual check-ins.

### Hook
`TrackingServices.groupContributions` (optional) is called by `TrackingCoordinator.sync` after the sources are read, inside
the same `SerialGate`, so every existing trigger (Today, connect, Sync now, observer ticks, foreground) runs it with the same
recent-sync window and it can never run twice at once. Linked sources are read and observed even when no personal goal uses
them. Views contain no logic.

## Not done / limits
- A day revised down to nothing (the reading vanished) is never un-sent: "never a zero" wins.
- Personal-only days that fall short are not un-ticked after a downward revision.
- The server's participation time zone stays the one chosen on joining; days beyond that zone's today wait until it arrives.
- Verified with fakes only. No real HealthKit data was read.
