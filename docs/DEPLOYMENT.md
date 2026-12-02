# Deploying InIt to a physical iPhone (development)

First install, signing, Supabase checklist and the full device guide: `docs/DEVICE_INSTALL.md` (authoritative).
This page is the short note for repeat installs. Read-only readiness check: `scripts/device-preflight.sh`.
The test plan for the phone: `docs/DEVICE_TEST_CHECKLIST.md`.

Backend: hosted Supabase project `init` (ref `gsrjkyklwiviisdonncn`), migrations 0001–0014 were applied when this was written; the tree now has 0001–0020 (see DEVICE_INSTALL.md section 7, including the `--include-all` caveat). No Vercel:
Supabase (Postgres + RLS + RPC + Auth) covers everything; no server code exists. The app code calls no
Storage bucket and no Realtime channel (media is local, presence/chat are polled RPCs); migration 0015 still creates the
private `circle-avatars` bucket for later use.

One-time: `supabase login`; `supabase link --project-ref gsrjkyklwiviisdonncn`; put URL, anon key,
`SUPABASE_PROFILE_SYNC = YES`, `SUPABASE_FRIENDS_SYNC = YES`, `DEVELOPMENT_TEAM` in
`Config/Secrets.Development.xcconfig` (gitignored). Phone: Developer Mode on, trust this Mac.
Free-signing profiles expire after 7 days: re-run the script to refresh.

Every update:
```
scripts/deploy-backend.sh --apply   # only when supabase/migrations changed (omit --apply = dry run)
scripts/deploy-iphone.sh            # tests, build, install over existing app (data kept), launch
```
Build number = git commit count. Installing over the same bundle id (`com.initapp.ios.dev`) keeps data.

## Account deletion (nothing here is applied or deployed by the change that added it)
- Must be deployed: migration `0025_account_deletion.sql` (`delete_my_account()`, a `BEFORE DELETE` trigger on
  `auth.users`, two foreign-key rule changes, a replaced join-request guard, a private `init_account_deletion` schema).
  A build that calls it against a project without 0025 shows "something went wrong, nothing was deleted" and deletes
  nothing. The migration creates a trigger on `auth.users`; the role that runs `supabase db push` (`postgres`) must be
  allowed to, as for the usual profile-on-signup trigger. Not run against a hosted database.
- BLOCKER, not built: Apple token revocation. A build that ships Sign in with Apple must revoke the user's Apple tokens
  on deletion. That needs an Edge Function with secrets (`APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY`,
  `APPLE_SERVICES_ID`) and server-side storage of the Apple refresh token, which `signInWithIdToken` does not provide
  (the authorization code must be exchanged at sign-in). None of it goes in the app.
- BLOCKER, not built: Storage cleanup. `init_account_deletion.storage_cleanup_queue` lists `circle-avatars/<circle id>/`
  prefixes of circles deleted with an account. SQL cannot delete Storage objects, so a scheduled service-side job must
  remove them through the Storage API, then the queue rows. Until then the files are unreachable but present. (The
  paragraph above says there are no Storage buckets; that predates 0015, which created the private `circle-avatars`.)
- Backups and logs keep deleted data for the plan's retention window: say so in the privacy policy.
- Details and the data map: docs/SECURITY.md "Account deletion".
