# ADR 0013: Friends, presence, shared focus and group challenges run on the server, with the app computing only what it shows

**Status:** Accepted · 2026-12-01

## Context
InIt's social features had grown in several worktrees at once. Each had a partial friends model,
and none of them stored presence, shared focus sessions or friend challenges anywhere two people
could both see. Doing things together needs one source of truth that both devices read, and it
must enforce who may see and do what, because the app holds only the publishable key.

## Decision

### Where things live
| Feature | Server (migration) | App |
|---|---|---|
| Friends | `friendships`, functions in 0007 | `FriendRepository`, `FriendsView` |
| Blocks | `user_blocks` (0003) | `SupabaseBlockRepository` keeps a device copy for instant hiding |
| Presence | `friend_presence` (0008), `friend_presence_devices` (0010) | heartbeat every 45 s while open |
| Shared focus | `focus_rooms`, `focus_room_events`, notes, invites (0011) | `FocusRoomRules`, `LockInView` |
| Group challenges | `group_challenges`, invitations, members, contributions (0012) | `GroupChallengeRules`, editor, Today section |
| Contact discovery | `discovery_settings`, `contact_match_usage` (0013) | `ContactNormalizer`, `FindFriendsView` |
| Direct messages | `direct_conversations`, `direct_messages` (0014) | `DirectChatView`, friend conversations in Messages |

Without a configured backend every one of these is unavailable or solo, and the screens say so.
Nothing pretends other people are present.

### Rules the server enforces
- Every write goes through a `security definer` function that acts as `auth.uid()`; tables grant
  API roles `select` only, filtered to the caller's own rows. Helpers that could reveal a block or
  a membership live in the `init_authorization` schema, which API roles can't reach.
- Blocks apply everywhere, in both directions, and the blocked person is never told.
- **Presence** has four states only (online, away, focusing, offline), is off until the person turns
  it on, and is computed from server time: a device silent for 2 to 5 minutes reads as away, then
  offline. Each device reports separately; the freshest, most active one wins.
- **Shared focus**: events are stamped with `clock_timestamp()` and an insertion sequence, never with
  a client time. An event id that was already stored changes nothing. Join rules: host; accepted
  friends of the host; circle members; invited people. A goal linked to a session never leaves
  the device; only an optional note is shared.
- **Group challenges**: invitations go only to accepted friends (or the challenge's circle);
  nobody is enrolled without accepting; contributions are keyed by (challenge, member, progress
  entry), so a re-sent entry replaces itself. Ranking is refused for sensitive areas.
- **Contacts**: only opted-in accounts, only by verified identifiers. Matching is transient and
  returns public profiles plus list positions, never an email or number. Five requests a day,
  500 identifiers each. Hashing on the device was rejected: phone numbers are too few to hide behind a hash.

### What the app computes
Each person's focus credit (`FocusRoomRules.summary`) and challenge contributions
(`GroupChallengeRules.contributions`) are pure functions over server data, with tests. Finishing a
session logs one entry per room and person (`FocusRoomRules.entry`), so it can't credit a goal twice.

### Milo
Milo suggests group challenges from deterministic templates (`GroupChallengeIdeas`) using the
request, the person's own interests and their friend count. Nothing about other people is read.
A suggestion only fills the editor; the person creates and invites.

## Consequences
- Two devices see the same rooms, invitations and totals because they read the same rows.
  `TwoAccountUITests` checks this with two accounts on two simulators against one local stack
  (`scripts/local-two-accounts.sh`): friend request and accept, presence, a shared focus room
  joined from the other phone, a Milo-drafted challenge, invitation and acceptance, and both
  phones showing the same members. It found that nil RPC parameters were being dropped (PGRST202).
- RPC parameter types write every key, nil as null: PostgREST matches functions by key names.
- Migrations 0007 to 0014 have SQL tests in `supabase/tests/`, run on a disposable local stack.
  None is applied to the hosted project.
- Not yet verified across two accounts: challenge contributions after a challenge starts, and
  direct messages. Not built yet: QR scanning, push notifications and Live Activities for focus.
