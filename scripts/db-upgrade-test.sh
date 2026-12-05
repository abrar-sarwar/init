#!/usr/bin/env bash
# Upgrade test (Req 20): existing rows survive the later migrations. On a DISPOSABLE local Postgres (Supabase image):
# resets it like scripts/db-test.sh, applies migrations up to and including CUTOFF (default 0030, the schema before the
# stabilization and beta migrations), COMMITS realistic data (supabase/tests/upgrade/seed_0030.sql), applies every
# remaining migration in filename order, then checks the data (supabase/tests/upgrade/verify_upgraded.sql).
# Never touches a hosted project.
# usage: scripts/db-upgrade-test.sh <container-name> [cutoff]   (container must already be running locally)
set -euo pipefail
cd "$(dirname "$0")/.."
C="${1:?usage: $0 <container-name> [cutoff]}"
CUTOFF="${2:-0030}"
case "$(docker port "$C" 5432 2>/dev/null || true)" in 0.0.0.0:*|127.0.0.1:*|"[::]:"*|"") ;; *) echo "refusing" >&2; exit 1 ;; esac
psqlc() { docker exec -i "$C" psql -X -q -v ON_ERROR_STOP=1 -U supabase_admin -d postgres "$@"; }

# The bare image has an empty storage schema (no Storage API). Test-only stand-ins for the two tables and the one
# function the migrations use; skipped when a real storage schema is present.
psqlc <<'SQL' >/dev/null
create table if not exists storage.buckets (
  id text primary key, name text not null, owner uuid, public boolean default false,
  file_size_limit bigint, allowed_mime_types text[], created_at timestamptz default now(), updated_at timestamptz default now());
create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets (id), name text, owner uuid,
  created_at timestamptz default now(), updated_at timestamptz default now(), metadata jsonb, unique (bucket_id, name));
alter table storage.objects enable row level security;
alter table storage.buckets enable row level security;
do $$ begin
  if to_regprocedure('storage.foldername(text)') is null then
    execute $f$create function storage.foldername(name text) returns text[] language sql immutable as
      'select (string_to_array(name, ''/''))[1:array_length(string_to_array(name, ''/''), 1) - 1]'$f$;
  end if;
end $$;
grant usage on schema storage to anon, authenticated, service_role;
grant select, insert, update, delete on storage.objects to authenticated;
grant select on storage.buckets to authenticated;
SQL

# Reset: what a previous run (of this script or db-test.sh) left behind.
psqlc <<'SQL' >/dev/null
do $$ declare s text; p record; begin
  for s in select nspname from pg_namespace where nspname like 'init\_%' loop execute format('drop schema %I cascade', s); end loop;
  for p in select policyname from pg_policies where schemaname='storage' and tablename='objects'
           and (policyname like 'circle-avatars:%' or policyname like 'profile-media:%' or policyname like 'beta-feedback:%') loop
    execute format('drop policy %I on storage.objects', p.policyname); end loop;
  perform set_config('storage.allow_delete_query','true',true);
  delete from storage.objects where bucket_id in ('circle-avatars', 'profile-media', 'beta-feedback');
  delete from storage.buckets where id in ('circle-avatars', 'profile-media', 'beta-feedback');
end $$;
SQL
psqlc -c "drop schema if exists public cascade; create schema public; grant usage on schema public to anon, authenticated, service_role;" >/dev/null
psqlc -c "delete from auth.users where id::text ~ '^[a-e]0000000-000[1-5]-4000-8000-0000000000'" >/dev/null 2>&1 || true
# The bare image has no GoTrue: the auth.users columns and auth.identities it adds (as in scripts/db-test.sh).
psqlc -c "alter table auth.users add column if not exists email text, add column if not exists email_confirmed_at timestamptz, add column if not exists phone text, add column if not exists phone_confirmed_at timestamptz, add column if not exists raw_user_meta_data jsonb, add column if not exists created_at timestamptz default now();" >/dev/null
psqlc -c "create table if not exists auth.identities (id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users (id) on delete cascade, provider text not null, provider_id text not null, identity_data jsonb not null default '{}', created_at timestamptz default now(), updated_at timestamptz default now());" >/dev/null

seeded=0
for f in supabase/migrations/*.sql; do
  name="$(basename "$f")"
  if [ "$seeded" = 0 ] && [[ "$name" > "${CUTOFF}~" ]]; then
    echo "seed supabase/tests/upgrade/seed_0030.sql (after ${CUTOFF})"
    psqlc <supabase/tests/upgrade/seed_0030.sql >/dev/null
    seeded=1
  fi
  echo "migrate $name"
  psqlc <"$f" >/dev/null
done
[ "$seeded" = 1 ] || { echo "cutoff ${CUTOFF} is at or after the last migration: nothing to upgrade" >&2; exit 1; }
echo "verify supabase/tests/upgrade/verify_upgraded.sql"
psqlc <supabase/tests/upgrade/verify_upgraded.sql
