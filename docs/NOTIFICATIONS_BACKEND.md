# Notifications backend

Server side of InIt's notification system: `supabase/migrations/0032_notifications.sql`,
`supabase/tests/notifications.sql` and the `send-push` Edge Function (`supabase/functions/send-push/index.ts`).
Nothing here has been deployed, scheduled or applied to a hosted project.

## What the migration adds

| Object | Purpose |
| --- | --- |
| `push_devices` | One row per APNs device token (`token` hex and unique, `environment` `sandbox`/`production`, `platform` `ios`, `app_version`, `created_at`, `last_seen_at`). The owner can read their own rows. There are no direct writes. At most 10 devices per person; the oldest is dropped. |
| `register_push_device(p_token, p_environment, p_app_version)` → boolean | Upserts the token for `auth.uid()`. A token that belonged to another account (someone else used this phone) moves to the caller. Returns `false` for a malformed token or an unknown environment. |
| `unregister_push_device(p_token)` → boolean | Sign-out. Deletes the token only if it belongs to the caller. |
| `notification_preferences` | One row per person. Columns: `social`, `circles`, `goal_reminders`, `milo`, `achievements` (default true), `recommendations` (default **false**, AI, opt-in), `daily_summary` (false), `weekly_summary` (true), `sensitive_previews` (false), `competitive` (false), `quiet_start_minute`/`quiet_end_minute` (0..1439, default 1320/480 = 22:00-08:00; **start = end means no quiet hours**; start > end wraps midnight), `time_zone` (default `UTC`), `reminder_frequency` (`off`/`gentle`/`standard`), `updated_at`. RLS lets a person select, insert and update only their own row, so the client upserts it directly. A missing row means the defaults. |
| `notifications` | Persistent history and the push outbox. Columns: `id, user_id, kind, category, title (<=80), body (<=180), link (initapp://...), actor_id, circle_id, dedupe_key, created_at, read_at, deliver_after, push_state (pending/sent/suppressed/failed/skipped), push_attempted_at`, with `unique (user_id, dedupe_key)`. The recipient can read only their own rows, and rows whose actor they have blocked are hidden. Authenticated users cannot insert, update or delete. |
| `mark_notifications_read(p_ids uuid[])` → integer and `mark_all_notifications_read()` → integer | Set `read_at` on the caller's rows only. Return the number of rows changed. |
| `init_enqueue_notification(p_user, p_kind, p_title, p_body, p_link, p_actor, p_circle, p_dedupe_key, p_category)` → uuid or null | Internal. Every trigger goes through it. See the rules below. Not executable by anon or authenticated. |
| Triggers | `friendships` insert → recipient gets `friend_request`. `accepted_at` set → requester gets `friend_accepted`. `circle_join_requests` insert → circle owner and admins get `circle_join_request`. `direct_messages` insert → the other person gets `direct_message`. `challenge_invitations` insert (or re-invite back to pending) → invitee gets `circle_invitation`. `circle_activity_events` insert → circle members (see below). `user_blocks` insert → waiting pushes between the two people become `suppressed`. `profiles` delete → notifications in other people's histories that name the person go too. |
| `claim_pending_notifications(p_limit)` | Sending side only. Picks due rows (`push_state = 'pending'`, `deliver_after <= now()`) with `for update skip locked` and stamps `push_attempted_at`. Returns `id, user_id, kind, category, title, body, link, actor_id, actor_name, circle_id, circle_name, dedupe_key, created_at, sensitive_previews, devices` (`devices` is a JSON array of `{token, environment}`). A row stamped more than 5 minutes ago with no outcome is picked again. Pending rows older than a day become `skipped`. |
| `finish_notification_push(p_id, p_state)`, `remove_push_device(p_token)`, `prune_notifications()` | Sending side only. Record the outcome (`sent`/`failed`/`skipped`/`suppressed`, once per row), delete a dead token, and delete history older than 60 days. |

### Enqueue rules (`init_enqueue_notification`)

1. Never notify a person about their own action. Never notify across a block, in either direction (`user_blocks`).
2. Category switched off → nothing is stored. Category gates:
   - `social`, `circles`, `milo`, `achievements` use the switch of the same name.
   - `goals` uses `goal_reminders`, and also needs `reminder_frequency <> 'off'`.
   - `focus` uses `goal_reminders`.
   - `recommendations` needs the explicit opt-in.
   - `summaries` uses `weekly_summary`, except dedupe keys starting `daily_summary:`, which use `daily_summary`.
3. Dedupe: `on conflict (user_id, dedupe_key) do nothing`.
4. Cooldown: the same kind with the same actor and circle within 10 minutes is skipped. For example, a burst of
   messages from one friend gives one notification.
5. Daily cap: after 12 pushes in a rolling 24 hours, the row is still stored, so it shows in the in-app history, but
   with `push_state = 'skipped'`.
6. Quiet hours: if the recipient's local time (`time_zone`) is inside the range, `deliver_after` is set to the end
   of quiet hours. `start = end` is never quiet.

### Kinds, categories and copy

The kind and category strings are exactly the lists in the contract. Category for each kind:

| Kind | Category |
| --- | --- |
| `friend_request`, `friend_accepted`, `direct_message`, `shared_goal` | `social` |
| `circle_invitation`, `circle_join_request`, `circle_message`, `accountability`, `challenge_update`, `milestone` | `circles` |
| `goal_reminder` | `goals` |
| `focus_complete` | `focus` |
| `weekly_summary` | `summaries` |
| `achievement` | `achievements` |
| `milo` | `milo` (a caller may pass `p_category = 'recommendations'` for AI suggestions) |

What the triggers write. A name is the profile's display name, cut to 40 characters, or "Someone" if there is none.

| Source | Kind | Title / body | Link |
| --- | --- | --- | --- |
| Friend request | `friend_request` | "<Name> sent you a friend request" / "Accept to see each other's progress." | `initapp://friends` |
| Request accepted | `friend_accepted` | "<Name> is in" / "You can see each other's progress now." | `initapp://friends` |
| Join request | `circle_join_request` | "Someone wants into <Circle>" / "Open the circle to answer." | `initapp://circle/<id>` |
| Direct message | `direct_message` | "<Name> sent you a message" / "Tap to read it." (never the message text) | `initapp://messages` |
| Commitment invitation | `circle_invitation` | "You're invited to <title>" / "Same goal. Different people." The title becomes "a new commitment" when the commitment has a sensitive category (finance, habit_reduction, wellness, recovery, sleep) or sensitive tags, or its text looks body- or health-related. | `initapp://commitment/<id>` |
| `milestone_reached` | `milestone` | "<Circle> is halfway there" (50), "is 25% / 75% of the way there", "reached the goal" (100) / "Your circle is on a roll." | `initapp://circle/<id>` |
| `challenge_completed` | `challenge_update` | "<Circle> did it" / "Everyone showed up." | same |
| `member_completed_commitment` | `accountability` | "<Name> just checked in" / "Your circle is active." | same |
| `challenge_started` | `challenge_update` | "<Circle> started something new" / "Join in when you're ready." | same |
| `member_joined` | `accountability` | "<Name> joined <Circle>" / "Say hello when you get a chance." | same |

Circle activity follows `circle_notification_preferences`:

- `muted`: nothing.
- `mentions_and_milestones` (the default when there is no row): `milestone_reached` and `challenge_completed`.
- `all`: those, plus `member_completed_commitment`, `challenge_started` and `member_joined`.
- `hidden_kinds` are always respected.
- The person who caused the event is never notified. For circle-wide events, whose `actor_id` is null, that is the
  `publisher_id`.
- `achievement_unlocked` and `focus_session_completed` events do not notify.

Dedupe keys:

- `friend_request:<requester>:<UTC date>` (one a day per person)
- `friend_accepted:<recipient>`
- `circle_join_request:<request id>`
- `direct_message:<message id>`
- `circle_invitation:<commitment id>`, with `:<epoch>` added for a re-invite
- `circle_event:<event id>`

## Push payload (contract with the iOS client)

```json
{"aps":{"alert":{"title":"...","body":"..."},"sound":"default","thread-id":"<category>|<circle_id or actor_id or kind>","category":"FRIEND_REQUEST","mutable-content":1},
 "init":{"v":1,"id":"<notification uuid>","kind":"friend_request","category":"social","link":"initapp://friends","dedupe":"<dedupe_key>",
         "to":"<recipient user id>","actor_id":"<uuid>","circle_id":"<uuid>",
         "actor_name":"…","actor_avatar":"https://…","circle_name":"…","circle_art":{"kind":"emblem","emblem":"book","bg":"forest","fg":"cream"},
         "circle_image":"<signed https url, 1 h>","progress":{"done":50,"total":100,"label":"of the goal"},"private":true}}
```

- `aps.category` sets the buttons and the expanded view:
  - `FRIEND_REQUEST` (Accept / Not now): `friend_request`
  - `CIRCLE_INVITE` (Join): `circle_invitation`, `circle_join_request`
  - `MESSAGE` (Reply): `direct_message`, `circle_message`
  - `PROGRESS` (Cheer): `friend_accepted`, `shared_goal`, `accountability`, `challenge_update`, `milestone` and the
    other shared-progress kinds
  - `ACHIEVEMENT`
  - `REMINDER` (In an hour): `goal_reminder`, `milo`, `focus_complete`
  - `GENERAL` otherwise

  `apsCategory` in `send-push` and `PushPayload.Category(kind:)` in the app must agree.
- `to` is always sent. The app refuses to act on a push whose `to` isn't the signed-in account.
- `actor_id` and `circle_id` are always sent when known: the app needs them for actions.
- `actor_name`, `actor_avatar` (HTTPS only), `circle_name`, `circle_art` and `circle_image` are sent only when the
  preview isn't private. `circle_image` is a one-hour signed URL to the private `circle-avatars` bucket, made by
  `send-push`.
- `progress` (`done`, `total` 1–10000, `label`) comes from `notifications.progress`. Milestones carry the circle's
  percentage.
- `private: true` means generic words. The device then downloads no photo and shows no name or face.
- Headers:
  - `apns-push-type: alert`
  - `apns-topic: <bundle id>`
  - `apns-collapse-id`: the dedupe key, cut to 64 bytes
  - `apns-priority: 10` (`5` for the `summaries` category)
- When `sensitive_previews` is false, `direct_message` and `goal_reminder` are sent with `private: true` and generic text: "New message" /
  "Open InIt to read it." and "A reminder from InIt" / "Open InIt to see it.". The full text stays in the in-app
  history.

## send-push Edge Function

`supabase/functions/send-push/index.ts` uses Deno, `fetch` (HTTP/2 through ALPN) and WebCrypto. It has no third-party
dependencies and no package manifest. Each POST does this:

1. Checks `Authorization: Bearer <SEND_PUSH_SECRET>`.
2. Claims batches of 100 for up to about 45 s.
3. Builds the payload and sends it to every device of the recipient, at `https://api.sandbox.push.apple.com` or
   `https://api.push.apple.com` depending on the device's environment. The ES256 provider JWT (`kid` = key id,
   `iss` = team id) is signed with WebCrypto from the `.p8` key and cached for 50 minutes.
4. On HTTP 410, `BadDeviceToken` or `Unregistered`, calls `remove_push_device`.
5. Records the result with `finish_notification_push`:
   - `sent` if any device accepted it
   - `skipped` if the person has no devices, or all their tokens were dead
   - `failed` otherwise

Secrets it reads:

- `SUPABASE_URL` and the server key: the platform injects these into every Edge Function. Nothing in the repo holds
  them.
- `SEND_PUSH_SECRET`
- `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_PRIVATE_KEY`
- `APNS_BUNDLE_ID`
- Optional `APNS_BUNDLE_ID_SANDBOX`, if sandbox builds use the `.dev` bundle id.

## Still missing before pushes can work

1. **Apple Developer account**:
   - Turn on the Push Notifications capability on the App IDs `com.initapp.ios` (and `com.initapp.ios.dev` if it is
     used).
   - Create an APNs authentication key (Keys → "+" → Apple Push Notifications service). Download
     `AuthKey_<KEYID>.p8`, which can be downloaded only once, and note the Key ID and the Team ID.
2. **App**: the `aps-environment` entitlement (`development` for debug and TestFlight-from-Xcode builds,
   `production` for App Store and TestFlight distribution), and regenerated provisioning profiles that include push.
   This belongs to the client side. The `environment` the app sends must match the entitlement of the build.
3. **Secrets on the hosted project.** These commands were **NOT run**:
   ```bash
   supabase secrets set APNS_KEY_ID=<key id> APNS_TEAM_ID=<team id> APNS_BUNDLE_ID=com.initapp.ios
   supabase secrets set APNS_BUNDLE_ID_SANDBOX=com.initapp.ios.dev      # only if dev builds use that id
   supabase secrets set APNS_PRIVATE_KEY="$(cat AuthKey_<KEYID>.p8)"
   supabase secrets set SEND_PUSH_SECRET="$(openssl rand -hex 32)"
   ```
4. **Apply the migration and deploy the function. DONE on 2026-12-04**, with the owner's approval, on the hosted
   project.
   - 0032 was applied after the hosted 0041–0043, with `supabase db push --linked --include-all`. It was pushed from a
     staging folder that held only the migrations already on production, plus 0032; 0031 and other unapproved
     migrations were left out. Before that, the same order was tested on a disposable Postgres (all suites passed).
   - `send-push` was deployed with `--no-verify-jwt`; the function checks its own secret. Without its secrets it refuses
     every call at the secret check, before claiming anything.
5. **Schedule it.** Not set up. Either of these works:
   - **pg_cron + pg_net** in the project:
     `select cron.schedule('send-push', '* * * * *', $$ select net.http_post(url := 'https://<ref>.supabase.co/functions/v1/send-push', headers := jsonb_build_object('Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'send_push_secret'))) $$);`
     Store the secret in Vault and never in a migration. Add a daily
     `select cron.schedule('prune-notifications', '17 3 * * *', 'select public.prune_notifications()');`.
   - **An external cron** (for example GitHub Actions or another scheduler) that POSTs to the function URL with the
     bearer secret every minute.

   Every minute is enough. Rows held by quiet hours are picked up on the first run after `deliver_after`.

## How to run the SQL test

On a disposable Postgres only, never a hosted project:

```bash
docker run -d --name init-notifications-test-db -p 127.0.0.1:55432:5432 -e POSTGRES_PASSWORD=postgres ghcr.io/supabase/postgres:17.12.0.002
# The bare image has an empty storage schema; 0015 needs storage.objects/buckets. Load the storage-api tenant
# migrations (copied from the public.ecr.aws/supabase/storage-api:v1.98.8 image, /app/migrations/tenant) in numeric
# order with `set storage.install_roles = 'false';` first; or use scripts/db-test-stack.sh on a CLI stack.
scripts/db-test.sh init-notifications-test-db supabase/tests/notifications.sql
```

A passing run prints `notifications: all checks passed` and rolls back.

Two harness caveats:

- `scripts/db-test.sh` drops and recreates `public`, which loses Supabase's default function privileges for that
  schema. The test therefore grants the server role EXECUTE on the four sending functions, marked as a test-only
  stand-in. On a real stack those privileges come from `ALTER DEFAULT PRIVILEGES ... IN SCHEMA public`, which
  `\ddp` shows for `postgres` and `supabase_admin`. The migration cannot name the role itself:
  `SupabaseSchemaContractTests` forbids that literal in migrations.
- `integration_chain.sql` needs `auth.sessions`, which only GoTrue creates. Add a stand-in table on a bare
  container.

## What was verified and what was not

Verified on 2026-12-03 in a disposable `ghcr.io/supabase/postgres:17.12.0.002` container (bare image, storage-api
tenant schema loaded, `auth.sessions` stand-in):

- The full chain `0001`-`0030` plus this migration applies (run when it was still numbered 0031; renumbered to 0032 because `feature/init-ai-foundation` holds 0031). Not yet run together with `0031_ai_foundation.sql`.
- `notifications.sql` passes: 104 checks.
- `friendships`, `direct_messages`, `account_deletion`, `integration_chain` (including its SECURITY DEFINER and RLS
  catalog checks), `group_commitments`, `group_commitment_invitations`, `shared_circles`, `circle_achievements` and
  `review_fixes` still pass.
- The contract test's migration regexes (RLS, policies, grants matching policies, no forbidden literals) were
  reproduced with a script and hold. `make package-test` itself was not run.
- `send-push` was **not** run under Deno, because Deno is not installed, and `deno check` was not run. Under Node
  (type stripping, a stubbed `Deno` global), `payloadFor`, `collapseId` and the ES256 JWT were exercised: the payload
  matches the contract, and the signature verifies against the generated public key.

Not verified:

- No request was made to APNs.
- The function was not tested against a real Supabase stack (PostgREST RPC, real JWT roles).
- Scheduling was not tested.
- Quiet-hours behaviour was tested only with UTC and Europe/Berlin preference rows.
