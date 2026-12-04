#!/usr/bin/env bash
# Applies every migration to a DISPOSABLE local Postgres (Supabase image) and runs the SQL
# assertions in supabase/tests. Never touches a hosted project.
# usage: scripts/db-test.sh [container-name]   (container must already be running locally)
set -euo pipefail
cd "$(dirname "$0")/.."
C="${1:-init-circles-test-db}"
case "$(docker port "$C" 5432 2>/dev/null || true)" in 0.0.0.0:*|127.0.0.1:*|"[::]:"*|"") ;; *) echo "refusing" >&2; exit 1 ;; esac
psqlc() { docker exec -i "$C" psql -X -q -v ON_ERROR_STOP=1 -U supabase_admin -d postgres "$@"; }
psqlc <<'SQL' >/dev/null
do $$ declare s text; p record; begin
  for s in select nspname from pg_namespace where nspname like 'init\_%' loop execute format('drop schema %I cascade', s); end loop;
  for p in select policyname from pg_policies where schemaname='storage' and tablename='objects' and policyname like 'circle-avatars:%' loop
    execute format('drop policy %I on storage.objects', p.policyname); end loop;
  perform set_config('storage.allow_delete_query','true',true);
  delete from storage.objects where bucket_id = 'circle-avatars';
  delete from storage.buckets where id = 'circle-avatars';
end $$;
SQL
psqlc -c "drop schema if exists public cascade; create schema public; grant usage on schema public to anon, authenticated, service_role;" >/dev/null
# The bare image has no GoTrue, so auth.users lacks the columns GoTrue adds. Test-only stand-ins.
psqlc -c "alter table auth.users add column if not exists email text, add column if not exists email_confirmed_at timestamptz, add column if not exists phone text, add column if not exists phone_confirmed_at timestamptz, add column if not exists raw_user_meta_data jsonb, add column if not exists created_at timestamptz default now();" >/dev/null
# auth.identities (Google/Apple identities; 0045 reads it), shaped like GoTrue's columns that the migrations use.
psqlc -c "create table if not exists auth.identities (id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users (id) on delete cascade, provider text not null, provider_id text not null, identity_data jsonb not null default '{}', created_at timestamptz default now(), updated_at timestamptz default now());" >/dev/null
for f in supabase/migrations/*.sql; do echo "migrate $(basename "$f")"; psqlc <"$f" >/dev/null; done
for t in "${@:2}"; do echo "test $t"; psqlc <"$t"; done
