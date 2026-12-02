# Two-account API verification (real local Supabase stack)

Run 2026-12-02 against a real Supabase CLI 3.4.0 stack (GoTrue v2.198.0, PostgREST v16.6, storage-api v1.98.8, realtime
v2.177.1, Kong 2.8.1, Postgres 17.12.0.002; studio, imgproxy, edge runtime, analytics, vector and mailpit off), freshly reset to
the full chain `0001`-`0025`, after the full SQL suite passed on it. Nothing hosted was touched.

Script: `scripts/two-account-api-check.sh <supabase-project-dir> [--markdown out.md]` (Python client in
`scripts/two_account_api_check.py` and `scripts/stack_client.py`). Real GoTrue sessions (sign up, password grant, refresh),
requests through Kong with the publishable key and each user's own JWT; the service role is never used by a client and tokens
are never printed. It refuses any API URL that is not `http://127.0.0.1:<port>`. Accounts are fresh each run
(`alex-<run>@verify.local`, `bea-<run>@verify.local`, `cam-<run>@verify.local`), so it can be re-run on a used stack.

Two steps no client can do are done as the database owner through `docker exec psql` on this stack's own db container and are
printed as `HARNESS`: backdating a commitment 12 days (circle achievements only count days that began 24 hours after the
commitment was created and are over in every time zone, so a test cannot wait for them) and granting a growth-sourced profile
frame (finding F1). A harness recount at the end confirms no row of the deleted account remains.

RPCs answer HTTP 200 with a boolean or null for refusals (they are `security definer` functions that report rather than
throw); table reads that RLS empties answer 200 with `[]`; a missing privilege answers 403 (`42501`); a constraint violation
answers 400 or 409.

Result: **69 checks, 69 passed, 0 failed.** (Ids in the Detail column are random per run.)

## Results

| # | Check | Result | HTTP | Detail |
|---|---|---|---|---|
| 1 | sign up / sign in Alex, Bea, Cam (real GoTrue) | PASS | 200/200/200 |  |
| 2 | save_own_profile for all three | PASS | 200/200/200 |  |
| 3 | Bea reads Alex's public profile (any signed-in user) | PASS | 200 | one row |
| 4 | Bea cannot read Alex's private profile row | PASS | 200 | [] |
| 5 | Alex and Bea become friends | PASS | 200/200 |  |
| 6 | Alex creates a circle | PASS | 201 |  |
| 7 | Cam (stranger) may request but is not a member (request only) | PASS | 201 |  |
| 8 | Bea requests, Alex approves, Bea joins the circle | PASS | 201/200/201 |  |
| 9 | Cam sees the request-only circle row (discoverable by design) but none of its members | PASS | 200/200 | [] |
| 10 | Alex creates a TOGETHER commitment in the circle | PASS | 200 | true |
| 11 | Bea sees the invitation (names Alex) | PASS | 200 | one invitation, invitedByName Alex |
| 12 | Cam sees no invitation | PASS | 200 | [] |
| 13 | Cam lists no commitments | PASS | 200 | [] |
| 14 | Bea accepts (amounts withheld: completion only) | PASS | 200 | true |
| 15 | Cam cannot join the circle's commitment | PASS | 200 | false |
| 16 | Alex revises an earlier day (replaces it) | PASS | 200 | true |
| 17 | both contribute five derived daily values | PASS | 200 |  |
| 18 | revision kept five rows for Alex, the revised day reads 7 | PASS | 200 | [5, 7, 5, 5, 5] |
| 19 | Bea's amounts stay hidden from Alex (completion only: value 0, completed true) | PASS | 200 | five rows, all (0, true) |
| 20 | Bea sees Alex's amounts (he chose to share) and her own | PASS | 200 |  |
| 21 | shared total: Bea reads 52; Alex reads only 'target reached' (50) because Bea's amounts are withheld and only two contribute | PASS | 200 | bea=52 alex=50 |
| 22 | Cam (stranger) reads no total | PASS | 200 | null |
| 23 | Cam reads no contributions | PASS | 200 | [] |
| 24 | Cam reads no participants | PASS | 200 | [] |
| 25 | a finished (target reached) commitment takes no more days | PASS | 200 | false |
| 26 | personal-only metric: an amount is refused, a bare 'kept it' is accepted | PASS | 200/200 | amount=False completion=True |
| 27 | ranking without the member's consent records nothing | PASS | 200 | false |
| 28 | a plain member cannot start a ranking | PASS | 200 | false |
| 29 | a ranking of a body-weight style title is refused (400, check violation) | PASS | 400 | `23514` "ranking is refused for this metric" |
| 30 | Alex evaluates circle achievements (server side; the automatic post-contribution run is throttled to once a minute, so this one finds the unlock) | PASS | 200 | new=1 |
| 31 | 'First one together' appears for BOTH members | PASS | 200/200 | alex=[circle-first-commitment] bea=[circle-first-commitment] |
| 32 | Cam (stranger) cannot read it, see an overview, or evaluate | PASS | 200/200/200 | [] / [] / null |
| 33 | a solo contributor cannot unlock a circle achievement, however many days | PASS | 200/200 | new=0 rows=[] |
| 34 | Cam (in no circle) cannot unlock 'first-circle' | PASS | 200 | "rejected" |
| 35 | a backdated challenge cannot be created (0019 M1) | PASS | 200 | false |
| 36 | a self-made solo challenge cannot forge 'challenge-finisher' or 'pod-power' | PASS | 200 | ["rejected", "rejected"] |
| 37 | Alex (in a circle) unlocks the server-eligible 'first-circle' | PASS | 200 | "accepted" |
| 38 | claim_reward grants exactly once (granted, then already; one inventory row) | PASS | 200/200/200 | granted, already |
| 39 | Bea cannot claim a reward she holds no unlock for | PASS | 200 | "rejected" |
| 40 | FINDING F1: no client path owns a profile frame (growth source is never granted; claim rejected, equip refused) | PASS | 200/200 | claim=rejected equip=false |
| 41 | Alex equips the owned frame (inventory granted by HARNESS) | PASS | 200 | true |
| 42 | equipping an unowned frame is refused | PASS | 200 | false |
| 43 | a direct write of the equipped column is refused (column grants) | PASS | 403 | `42501` |
| 44 | Bea (friend and circle-mate) sees the frame; Cam (stranger) does not | PASS | 200/200 | bea=profileframe:leaf cam=null |
| 45 | before blocking: friends see each other's presence | PASS | 200/200 |  |
| 46 | Alex blocks Bea | PASS | 201 |  |
| 47 | after blocking: neither sees the other's presence | PASS | 200/200 | [] / [] |
| 48 | after blocking: neither sees the other's profile or cosmetics | PASS | 200/200 | [] / [] |
| 49 | after blocking: neither sees the other's contributions | PASS | 200/200 | alex sees 5 rows (his own), bea sees 0 |
| 50 | after blocking: neither appears in the other's participant list | PASS | 200/200 |  |
| 51 | Bea cannot forge or read Alex's block row | PASS | 403 |  |
| 52 | Alex unblocks Bea (204) | PASS | 204 |  |
| 53 | after unblocking: presence is visible again | PASS | 200 |  |
| 54 | Bea leaves the circle (204) | PASS | 204 |  |
| 55 | Bea loses access immediately (roster read, commitment roster, total, achievements, evaluation, record, contributions) | PASS | 200 x7 | [], [], null, [], null, false, [] |
| 56 | Bea is re-admitted through a fresh request (an old approval is single use) | PASS | 201/201 |  |
| 57 | Bea deletes her account with her own JWT (delete_my_account) | PASS | 200 | true |
| 58 | Bea's old refresh token no longer refreshes (real GoTrue) | PASS | 400 | refresh_token_not_found |
| 59 | Bea's old access token is refused by GoTrue /user | PASS | 403 | user_not_found |
| 60 | Bea cannot sign in again (invalid credentials) | PASS | 400 |  |
| 61 | her still-valid JWT cannot recreate a profile (save_own_profile answers false) | PASS | 200 | false |
| 62 | her stale JWT creates nothing (circle, commitment, goal all refused by the foreign keys) | PASS | 409/409/409 | `23503` |
| 63 | HARNESS recount: no profile, auth user, contribution or membership row of Bea remains | PASS | - | 0 0 0 0 |
| 64 | Alex still owns and reads the circle | PASS | 200 |  |
| 65 | the circle's achievement remains after Bea's deletion | PASS | 200 | [circle-first-commitment] |
| 66 | Alex's roster lists only Alex | PASS | 200 |  |
| 67 | Alex's commitment total no longer includes Bea (27 = his five days with one revision) | PASS | 200 | total=27 |
| 68 | Alex's frame and profile are unchanged | PASS | 200 |  |
| 69 | a fresh evaluation after the deletion succeeds | PASS | 200 | new=0 |

## What the run established

- Alex creates a circle, Bea joins through the request and approval flow, and Alex's together commitment reaches Bea as an
  invitation (`list_my_commitment_invitations`) that she accepts. Cam, who is in no circle, sees no invitation, no commitment,
  no roster, no contribution and no total.
- Both contribute five derived days; a revision replaces the earlier day (no extra row). Bea's amounts, withheld by "completion
  only", read as 0 with `completed: true` for Alex. Because only two people contribute and Bea's amounts are withheld, Alex's
  `commitment_total` answers only the target (50), while Bea, whose co-contributor shares amounts, reads the true 52. A
  personal-only metric refuses an amount and accepts "kept it"; a ranking without the member's consent records nothing; a plain
  member cannot start a ranking; a body-weight title is refused (400).
- The server evaluated "First one together" for both members, never for Cam, and a solo contributor in a circle of one unlocks
  nothing however many days. A self-made solo challenge cannot forge `challenge-finisher` or `pod-power`; a backdated challenge
  cannot be created; `claim_reward` grants once and answers `already` after.
- Blocking is symmetric for presence, profile and cosmetics, contributions and the roster, and a third person cannot forge or
  read a block. Leaving the circle removes access at once.
- Deleting an account through `delete_my_account` with the person's own JWT: GoTrue then answers `refresh_token_not_found` (400)
  for the old refresh token, `user_not_found` (403) for the old access token and 400 for a new password sign-in. The old access
  token is still a validly signed JWT until it expires, so PostgREST accepts it, but every write is refused by the foreign keys
  (409) and `save_own_profile` answers false. Alex keeps the circle, its achievement, his frame, and a total of 27 without Bea.

## Findings

- **F1 (medium, feature gap, not security): profile frames and banners cannot be owned through any client path.** All four
  `profileframe:*` and `profilebanner:*` rewards have growth sources; `claim_reward` (0019) rejects every non-achievement source
  and nothing else writes `cosmetic_inventory`. On the real chain `claim_reward('profileframe:leaf', ...)` answers `rejected`
  and `set_profile_cosmetics` answers false, so 0024's visibility rules can only be exercised with inventory granted as the
  database owner, as this run and `supabase/tests/profile_cosmetics.sql` do. ADR 0020 records the decision as not yet made (a
  server that trusts a device-derived growth claim, or a server-derivable growth rule). Until then the equip UI can never
  succeed for a real user. Not fixed here: it is a product and security decision, not a defect in one migration.
- **F2 (low, test hygiene, fixed): `supabase/tests/circle_identity.sql` left `public._t` behind.** The helper was created
  before `begin`, so the rollback kept it: a PUBLIC-executable function in the public schema of any database the test ran on
  (invisible to `scripts/db-test.sh`, which drops `public` first; found by the catalog check in `integration_chain.sql` on the
  real stack).
- **O1 (no change): the circle row of a request-only circle is readable by every signed-in user** (documented discoverability,
  `supabase/README.md`); members, roster, achievements and contributions are not.
- **O2 (documented in SECURITY.md): evaluation is caller-relative** (blocked members are ignored for whoever evaluates), so
  the first evaluation to unlock wins and everyone then sees it.

## Shared circles (migration 0029)

Run 2026-12-02 on a real Supabase CLI 3.4.0 stack (project `w10circles`, ports 600xx; db, auth, storage, realtime, rest and kong
only) freshly reset to `0001`-`0029`. `scripts/two-account-api-check.sh` still passes **69 of 69**. The new script,
`scripts/circles-api-check.sh <project dir> [--markdown out.md]` (`scripts/circles-api-check.py`), uses real GoTrue sessions for
Alex (owner), Bea (member), Cam (stranger), Dee (applicant) and Eve (rate limit), and makes the same table and RPC calls
`SupabaseCircleRepository` makes. Two HARNESS steps (printed as such): reading the codes of a private and a request-only circle as the
database owner to prove their refusal is the rule and not a typo, and backdating the rate-limit ledger 11 minutes.
Void RPCs answer 204; a raised refusal answers 400 (message is the code the app maps) or 403 (`42501`).

Result: **32 checks, 32 passed, 0 failed.**

| # | Check | Result | HTTP | Detail |
|---|---|---|---|---|
| 1 | sign up / sign in Alex, Bea, Cam, Dee with profiles (real GoTrue) | PASS | 200/200/200/200 |  |
| 2 | Alex creates an invite-only circle (the same table insert the app makes) | PASS | 201 |  |
| 3 | the creator is the owner member, created atomically by the database | PASS | 200 | [{"user_id": "68945e57-f188-4208-9910-2ee80392a312", "role": "owner"}] |
| 4 | Alex reads his invite code right after creating (10 characters, no 0/O/1/I) | PASS | 200 | code length 10 |
| 5 | my_circles returns the circle with Alex as owner and no code field | PASS | 200 | ["about", "avatar_path", "background_color_id", "created_at", "emblem_id", "focus_categories", "foreground_color_id", "id", "identity_kind", "initials", "is_official", "leaderboard_enabled", "member_c... |
| 6 | Cam cannot read the code, the members, the member list, the detail or the row of an invite-only circle | PASS | 200/200/200/200/200 |  |
| 7 | Cam cannot add himself to the circle by inserting a membership row (403 RLS) | PASS | 403 | "new row violates row-level security policy for table \"circle_members\"" |
| 8 | nobody can write a code through the table (403) | PASS | 403 |  |
| 9 | an anonymous caller (publishable key, no sign-in) cannot redeem (401/403) | PASS | 401 | "permission denied for function redeem_circle_invite" |
| 10 | Bea redeems the code (any case, spaces, hyphen) and gets the circle id | PASS | 200 | "0417e24e-ad33-4e35-89ed-3548cf750ef0" |
| 11 | redeeming again succeeds and adds nobody (idempotent) | PASS | 200/200 |  |
| 12 | Bea appears in Alex's member list WITH her public profile | PASS | 200 | {"user_id": "c382b28b-13c3-4edb-8c53-f613a42468d0", "member_role": "member", "joined_at": "2026-12-02T11:53:53.008663+00:00", "handle": "bea... |
| 13 | Bea, a member, reads the code and the detail (role member, 2 members) | PASS | 200/200 |  |
| 14 | an unknown code, a private circle's code, a request-only circle's code and an empty code all fail identically (200 null) | PASS | 200/200/200/200 | [null, null, null, null] |
| 15 | HARNESS: those codes are real (the test knows them as the database owner), so the refusal is the rule, not a typo | PASS | - |  |
| 16 | the member limit holds: the second seat is taken, the third redeem fails like a wrong code | PASS | 200/200 |  |
| 17 | a limit below the current members is refused (400 limit_below_members) | PASS | 400 | "limit_below_members" |
| 18 | joining an open circle works once; when full the next join is refused (400 circle_full) | PASS | 204/400 |  |
| 19 | a person Alex blocked cannot redeem, see an open circle's detail or its discovery card, or join it | PASS | 200/200/200/403 |  |
| 20 | Dee requests twice (idempotent); only Alex lists the request, with her profile; Dee cannot approve herself (403) | PASS | 204/204/200/200/403 |  |
| 21 | Alex approves: Dee is a member; approving again says no_such_request (400) | PASS | 204/200/400 |  |
| 22 | Bea (admin) cannot remove the owner (403 not_allowed) | PASS | 200/403 | "not_allowed" |
| 23 | the owner cannot leave without transferring (400 owner_cannot_leave) | PASS | 400 |  |
| 24 | a plain member cannot remove anyone (403); Alex removes Cam (204) and Cam is gone from the circle | PASS | 403/204/200 |  |
| 25 | Bea leaves (204) and immediately loses the circle, its code and its members | PASS | 204/200/200 |  |
| 26 | Alex transfers ownership to Bea (204) and can then leave (204) | PASS | 204/204/200 |  |
| 27 | only an admin regenerates a code (403 for Cam); the old code stops working and the new one works | PASS | 403/200/200/200 |  |
| 28 | discovery lists the open and request-only circles, never the private or invite-only ones, and no card carries a code | PASS | 200 | 5 cards |
| 29 | a discoverable circle has a detail card for strangers; a private one has none | PASS | 200/200 |  |
| 30 | adopting a device-local circle creates it under its own id with the caller as owner; again says exists; another account is refused (403) | PASS | 200/200/403/200 |  |
| 31 | the ninth wrong guess in ten minutes is refused (400 rate_limited), even for a valid code | PASS | 200...400/400 |  |
| 32 | HARNESS backdated the ledger 11 minutes: the limit lifts and the valid code works | PASS | 200 |  |
