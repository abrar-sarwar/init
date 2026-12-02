# Deploying InIt to a physical iPhone (development)

Backend: hosted Supabase project `init` (ref `gsrjkyklwiviisdonncn`), migrations 0001–0014. No Vercel:
Supabase (Postgres + RLS + RPC + Auth) covers everything; no server code exists. The app uses no
Storage buckets and no Realtime channels (media is local, presence/chat are polled RPCs).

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
