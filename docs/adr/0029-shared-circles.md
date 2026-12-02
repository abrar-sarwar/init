# ADR 0029: Circles are shared through the server, and the server, not the client, decides who is in one

**Status:** Accepted · 2026-12-02

## Context
Circles were device-local (`LocalCircleRepository`): two accounts on two phones could not share one. The end-to-end run
only passed because `scripts/e2e-bridge-circle.sh` copied the local circle onto the server as the database owner. The
tables, RLS and helper predicates from 0001 existed, but nothing let a person invite, redeem, request, approve, remove or
list safely, and 0001 admitted members only by an owner insert or an approved self-join, with no member limit, no block
check and no way to hand out a code without the server learning nothing about who guessed it.

## Decision

### Server (`supabase/migrations/0029_shared_circles.sql`)
- **Codes.** `circle_invites` holds one code per circle: 10 characters from `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` (no
  0/O/1/I, 32 symbols so `byte % 32` is unbiased, about 50 bits), generated in the database from `gen_random_uuid()`'s
  CSPRNG, never by the client (the earlier 6-character client code is not sent). RLS lets only members of circles whose
  visibility accepts codes (`public`, `invite_only`) read it; the table has no insert/update/delete grant. Owners and
  admins rotate it with `regenerate_circle_invite`; the old code stops working at once. Every circle has one (trigger and
  backfill) so a later switch from private to invite-only needs nothing else.
- **Redeeming.** `redeem_circle_invite(code)` is SECURITY DEFINER, `search_path = ''`, bound to `auth.uid()`, revoked from
  public and anon. It normalises (case, spaces, hyphens), is idempotent for an existing member, and has exactly one failure,
  `null`, for: no such code, a circle that does not accept codes, a full circle, and a blocked pair. It therefore never says
  whether a code exists. Failures are recorded in `circle_invite_attempts`; eight in ten minutes raises `rate_limited` for
  that person (even for a valid code). Success admits through `init_authorization.admit_circle_member`.
- **One choke point.** Every `circle_members` insert, from any path (these functions, an owner insert, an approved
  self-join), passes the `circle_members_enforce_admission` trigger: the circle row is locked while seats are counted
  (`circle_full`) and a block between the person and the circle's owner or any admin refuses (`not_allowed`). The 0001
  consume trigger gets one narrow exception, a transaction-local marker naming one (circle, person) pair that only
  `admit_circle_member` sets; no client route can set it, and the row policy still applies to client inserts.
- **Admission rules.** `join_public_circle` (open circles only), `request_to_join_circle` (request-only; a declined row is
  replaced so a person may ask again; 20 pending requests per person), `pending_circle_requests` and
  `resolve_circle_request` (owner or admin; approve admits immediately, the transaction keeps the request pending if the
  circle is full), `leave_circle` (an owner must transfer first: `owner_cannot_leave`), `remove_circle_member` (the owner
  removes anyone but themself, an admin removes plain members only, nobody removes an owner), `transfer_circle_ownership`
  (to a member; the former owner becomes admin).
- **Reading.** `my_circles()`, `discoverable_circles()` and `circle_detail(id)` return the typed `circle_card`, which has no
  code column. A private or invite-only circle does not exist for a non-member; a discoverable circle is hidden from
  someone blocked with its owner (also in the table policy). `circle_members_public(id)` lists members with their public
  profile for fellow members only, leaving out anyone blocked with the caller in either direction (no moderation exception,
  as for `circle_pod`).
- **Row guards.** `is_official` cannot be set by a client; a member limit below the current membership is refused
  (`limit_below_members`); at most 50 owned circles per person. New columns: `about`, `rules`, `member_limit`, `theme_id`,
  `leaderboard_enabled`, `is_official`. Two earlier policies are tightened (an admin can no longer delete another admin
  directly; discoverable circles respect blocks).
- **Account deletion** (0025) is unchanged: ownership passes on, an empty circle is deleted, and the new tables cascade
  (`supabase/tests/account_deletion.sql` and `shared_circles.sql` both cover it).

### Client
`SupabaseCircleRepository: CircleManaging, CircleMembershipObserving` (InItSupabase) makes those calls through
`SupabaseRPC` (token pinned, viewer verified), maps what the server raises to `CircleError` / `RepositoryError`, and keeps
a read-through copy per account (`CircleSnapshot` via `CircleSnapshotStoring`, on disk in InItPersistence, excluded from
backup) so lists, details, members and the owner's code open offline; writes need a connection. Membership observation is
a poll (20 s, doubling after failures up to 8x, ended with the stream); realtime was not added because the poll is enough
for a screen that is open. `AppContainer` wires it exactly where the other social repositories are wired (backend
configured and `syncsFriends`), otherwise `LocalCircleRepository` stays. Everything that reads circles or membership
(messages, commitments, challenges, activity, achievements, Wrapped, the screens) is handed the same `CircleSource`.

### Circles already on the device
On the first read after sign-in, the circles this person **owns** locally are uploaded once, under their own ids, through
`adopt_local_circle` (SECURITY DEFINER; the caller becomes owner; an id owned by someone else is refused; validated by the
same constraints and guards as a plain insert, so it grants nothing new). It is idempotent, ids already uploaded are
remembered, offline defers to the next read, and nothing local is deleted. Circles the person only belongs to, and their local
members, are not uploaded: those people never consented and do not exist on the server. Judged safe, so the read-only
"this device only" fallback was not built.

## Consequences and known limits
- Circle chat remains device-local (`LocalMessageRepository`); a circle's photo stays on the device (a circle with a photo is
  sent as the default emblem until the 0015 upload path is driven by the app); an admin may edit only name, description and
  picture (owner-only fields stay owner-only, tighter than the device repository); an admin removes plain members only;
  invite-only and private circles do not appear in discovery, and the default for a new circle stays `private`, which accepts
  no code, so sharing by code means choosing Invite only or Open.
- The two behaviours the device and server repositories honestly differ on: a full circle's code answers `full` on the device
  and "invalid" on the server (which never confirms a code), and the device lets an admin remove an admin.
- A removed person is not banned: a valid code readmits them; rotate the code to stop that.
