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
