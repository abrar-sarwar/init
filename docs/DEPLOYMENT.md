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
