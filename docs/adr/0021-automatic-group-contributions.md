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
  A day is clamped to the storage cap (ten times the larger of the daily and the member's own target). The clamp is a
  cap, not a verdict: a 12 km day against a 1 km target is stored at the cap and counts in full as a kept day, and nothing
  treats a clamped day as suspicious (evidence never discounts progress).
- Personal-only (the commitment's class or the source's): a tick (`value = 0, completed = true`) on kept days only. A day
  that fell short sends nothing, so the group never learns a sub-target number about someone's body.
- Competitive: only with the member's ranking consent and a source `SharingPolicy` allows to be ranked. "At most" limits
  are never added up or ranked (`isLimit`; `GroupCommitment` has no limit concept yet, so the sync service passes `false`).
- Sharing detail. In **together** mode the amount is needed for the shared total, so the day value is sent and the server
  hides it from others who chose done-or-not (ADR 0017: `commitment_total`). In **side by side** and **competitive** modes a
  member who chose "completion only" sends `value 0, completed true` on kept days only (the same shape as a personal-only
  tick): the amount never leaves the phone, and a kept day still counts through `completed`. A day that fell short sends
  nothing in that case.
- Sleep is counted in **hours** (default 7, step 0.5): HealthKit's sleep arrives as seconds and is converted to the
  commitment's unit, a night counts when it reaches the member's threshold, and only done-or-not is ever shared (sleep is
  never rankable and never framed medically).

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
- A refusal about the member's standing (`notParticipant`, `removed`, `ended`, `notConsenting`, `notAllowed`) is terminal for
  that commitment until the member's standing changes (state, time zone, sharing, consent, target): no retry storm.
  `record_commitment_contribution` answers only true/false and gives no reason, and `false` also covers moments that pass
  (a day the server does not count yet near midnight with a fast clock, the per-day cap), so the repository maps `false` to
  `invalidValue` and the feed treats that as "skip this day, keep the others, retry with backoff" and looks at the
  member's standing again on the next run. Standing problems are found from the participation read, never guessed from this
  answer.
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

### Hook and scheduling
`TrackingServices` holds ONE `GroupContributionSyncService` per signed-in user (`GroupSyncerHolder`, keyed by user id and
compared on every call, so an instance built for one account is never handed out for another). Its commitment cache, its fetch
backoff and its gate therefore live across runs. `TrackingCoordinator.sync` still sends after the sources are read for every
trigger except Today: **Today never waits for the network.** Its load reads the local sources
(`sync(..., sendingGroupDays: false)`) and, after first paint, starts one cancellable background send
(`TodayViewModel.startGroupSync`), which refreshes only the group section when it has sent something. Only commitments fed
automatically are read from the server (one list call plus a narrow `participation(in:viewer:)` per automatic commitment, never
a snapshot); a failed fetch records a retry-after (the outbox backoff, doubling to six hours) that automatic runs honour and
"Sync now" overrides. Linked sources are read and observed even when no personal goal uses them. Views contain no logic.

### Counting by itself needs the source to be ready
Choosing "by itself" (creating, accepting an invitation, joining) asks for that one source's own access from the tap that
chose it (`TrackingCoordinator.connect`, only that source's types). If it is refused or unavailable the commitment is
counted by hand with one kind line. The commitment card and Today's row read the live source state
(`TrackingCoordinator.groupSourceState`): anything but `ready` says "Apple Health isn't connected, so nothing is counted
yet." with Connect and Count it myself, and the hand check-in stays available. "Counted for you" is shown only while the
source is ready; a later revocation flips the same card.

## Not done / limits
- A day revised down to nothing (the reading vanished) is never un-sent: "never a zero" wins.
- Personal-only days that fall short are not un-ticked after a downward revision.
- The server's participation time zone stays the one chosen on joining; days beyond that zone's today wait until it arrives.
- Verified with fakes only. No real HealthKit data was read.
