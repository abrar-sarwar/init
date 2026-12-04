# Friends beta security review

Branch `release/friends-beta`. Scope: two findings from a read-only audit of `supabase/migrations`, checked against
the SQL and the iOS client before anything was changed. Fix: `supabase/migrations/0042_friends_beta_security.sql`
(**not applied to any hosted database**). Test: `supabase/tests/friends_beta_security.sql`.

## Findings

### 1. HIGH: a circle owner could put anyone into their circle, even as admin (verified, fixed)

Evidence:
- `0001_initial_schema.sql:810-828`, policy `circle_members: owner admits, or self-join with approved request`: the
  only limits on the owner branch are `role <> 'owner'` and `public.is_circle_owner(circle_id)`. `user_id` is free,
  and `role` may be `'admin'`. No later migration changed this policy.
- `0029_shared_circles.sql:246-275` (`consume_circle_join_request`): an insert with no approved request is allowed
  when `circles.owner_id = auth.uid()`, so the owner as writer passes the trigger too.
- `0029_shared_circles.sql:209-241` (`enforce_circle_admission`): checks the seat limit and blocks only, never the
  added person's consent.

Impact: the added person becomes a circle-mate of every member, which opens goal signals (0030), circle-visible
achievements (0017/0020), cosmetics (0024), `circle_members_public` and the circle pod (0029), and challenge
invitations, all without their consent.

Client flows checked (none needs the owner branch):

| Flow | How it adds the row |
| --- | --- |
| Create a circle (`PostgrestCircleServer.swift:83`, insert into `circles`) | `handle_new_circle` trigger (SECURITY DEFINER) writes the owner row |
| Adopt a device-local circle (`PostgrestCircleServer.swift:150`, `adopt_local_circle`) | inserts into `circles`; same trigger |
| Redeem an invite code (`PostgrestCircleServer.swift:110`) | `redeem_circle_invite` -> `init_authorization.admit_circle_member` |
| Join a public circle (`PostgrestCircleServer.swift:114`) | `join_public_circle` -> `admit_circle_member` |
| Request / approve (`PostgrestCircleServer.swift:118,127`) | `request_to_join_circle`, then `resolve_circle_request` -> `admit_circle_member` |
| Legacy 0001 path (used by `scripts/two_account_api_check.py`) | the requester inserts their own `member` row after approval |

`InItSupabase` never inserts into `circle_members` (its only table access is a `select("role")` in
`SupabaseGroupCommitmentRepository.swift:190`). Role changes (owner promotes a member to admin) are UPDATEs and are
unchanged.

### 2. MEDIUM: sensor and place progress was readable by viewers of shared goals (verified, fixed)

Evidence: `0006_private_health_progress.sql:2-7` hides only `source = 'health_kit'` from non-owners. The source
CHECK (`0001_initial_schema.sql:213`) also allows `'motion'` and `'location'`, and the evidence CHECK
(`0002_product_expansion.sql:15-18`) adds `'attendance_detected'` ("the device saw this person at a saved place").
Anyone for whom `can_view_goal` is true (public goal, or a `circles` goal shared with a circle they are in) could
read those rows, including `recorded_at`, which for location entries is effectively an arrival time at a saved place.

Encodings: `ProgressSource` / `EvidenceClassification` in
`Packages/InItKit/Sources/InItCore/Progression/EvidenceClassification.swift` are stored as snake_case case names
(`health_kit`, `motion`, `location`, `attendance_detected`); `SupabaseSchemaContractTests.enumValuesMirrored` pins this.

Client dependency: none. `InItSupabase` never reads `progress_entries` (no `from("progress_entries")` anywhere in
`Packages/InItKit/Sources`), so no screen depends on reading another person's location or motion entries.

## What 0042 changes

1. The `circle_members` INSERT policy is altered in place and renamed to `circle_members: self-join with approved
   request`. The only row an API caller may insert is their own, as `member`, while holding an approved join request.
   Owner rows and every admission function run as SECURITY DEFINER and are not subject to row level security, so they
   keep working. The consume and admission triggers are unchanged.
2. The `progress_entries` read policy: non-owners see an entry only if its source is not `health_kit`, `location` or
   `motion` and its evidence is not `attendance_detected`. Owners see every own entry.

No data is deleted, no column or function is changed. Re-running 0042 is a no-op. The rollback statements are in the
migration header. Existing memberships are not touched; the header has a query that lists admin rows and members of
private circles (the places a forced membership would most likely show up) for the owner to review.

## Tests

- `supabase/tests/friends_beta_security.sql` (new): owner cannot insert others as member or admin, in private or public
  circles, or even after approving them; every legitimate path (owner row, adoption, invite code, public join, approval
  RPC, legacy self-join, promotion) still works; a viewer of a public goal sees only `manual` and `timer` entries, the
  owner sees all six. It fails without 0042 and passes with it.
- `supabase/tests/circle_identity.sql` step `owner admits admin` now fails by design: it seeds members by an owner
  insert under the `authenticated` role, which is exactly what 0042 forbids. The rest of that file passes when the
  members are seeded as the database superuser instead (checked with a scratch copy; the file itself was not edited).
  It needs updating by whoever owns it.
- `SupabaseSchemaContractTests.circleAdmissionRule` still passes, but only because it reads 0001's `create policy`
  text. Its name and assertions ("Owner is the admitting authority") describe the old rule and should be updated.

## Still open (not fixed here)

- **Email auto-confirm on the hosted project** lets someone sign up with another person's address without proving it,
  and `match_contacts` (`0013_contact_discovery.sql:76`) then presents them as that person to anyone who has the address
  in their contacts (impersonation through contact discovery).
- **Joining a public circle makes you a circle-mate of everyone in it**, which unlocks the same circle-mate surfaces as
  finding 1 for any stranger who joins. A product decision: public circles may need a narrower audience for goal
  signals, achievements and cosmetics.
- **No rate limits** on `change_friendship` (0007), `open_focus_room` (0011), `send_direct_message` (0014) or join
  requests beyond the 20-pending cap in `request_to_join_circle` (0029). Only invite-code redemption is throttled.
- **`public_profiles` enumeration** (0001, 0004, 0024): any signed-in user can page through every profile.
- **Hosted auth settings are not version-controlled** (confirmation, providers, redirect URLs, rate limits), so they
  cannot be reviewed or reproduced from the repo.
- **No backups / point-in-time recovery documented** for the hosted project.
- 0042 is numbered to leave room for migrations on other branches (0032+). Whoever merges must check that no other
  migration re-creates the `circle_members` insert policy or the `progress_entries` read policy after it.
