#!/usr/bin/env bash
# HARNESS ONLY. Mirrors a DEVICE-LOCAL circle onto YOUR OWN local Supabase stack.
#
# Why this exists: in the app today circles are device-local (`LocalCircleRepository`, see
# docs/CIRCLE_IDENTITY_INTEGRATION.md "Known gaps"): creating a circle and redeeming its invite code never reach the
# server, but group commitments, circle achievements and cosmetic rewards are server features that check
# `circles` / `circle_members`. Until an in-app Supabase circle repository exists, the end-to-end flow needs the
# server rows to exist. This script inserts the circle row (same id the app uses), the owner membership (the trigger
# does that) and the other members, as the database OWNER through `docker exec psql`. It writes nothing else.
# Every use prints lines starting with `HARNESS:`.
#
# usage: scripts/e2e-bridge-circle.sh <supabase-project-dir> <circle-id> <circle-name> <owner-email> <member-email>...
#
# Refuses anything that is not a container of a local stack.
set -euo pipefail

PROJECT="${1:?usage: $0 <supabase-project-dir> <circle-id> <circle-name> <owner-email> <member-email>...}"
CID="${2:?circle id}"; NAME="${3:?circle name}"; OWNER="${4:?owner email}"; shift 4
printf '%s' "$CID" | grep -qE '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' || { echo "refusing: not a uuid" >&2; exit 1; }
printf '%s' "$NAME" | grep -qE "^[A-Za-z0-9 ]{1,80}$" || { echo "refusing: circle name must be plain letters, digits and spaces" >&2; exit 1; }
for e in "$OWNER" "$@"; do printf '%s' "$e" | grep -qE '^[A-Za-z0-9._@+-]+$' || { echo "refusing: odd email" >&2; exit 1; }; done

PID="$(sed -n 's/^ *"project_id": *"\([^"]*\)".*/\1/p' "$PROJECT/supabase/config.jsonc" | head -1)"
[ -n "$PID" ] || { echo "refusing: no project_id" >&2; exit 1; }
API="$(cd "$PROJECT" && supabase status -o env 2>/dev/null | sed -n 's/^API_URL="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p')"
case "$API" in http://127.0.0.1:*) ;; *) echo "refusing: $API is not a local stack" >&2; exit 1 ;; esac
C="supabase_db_$PID"
case "$(docker port "$C" 5432 2>/dev/null | head -1)" in 0.0.0.0:*|127.0.0.1:*|"[::]:"*) ;; *) echo "refusing: $C is not a local db container" >&2; exit 1 ;; esac

echo "HARNESS: mirroring device-local circle $CID ('$NAME', owner $OWNER, members $*) onto local stack $PID. In-app circle sync does not exist yet."
{
  echo "begin;"
  echo "insert into public.circles (id, owner_id, name, visibility) select '$CID', u.id, '$NAME', 'private' from auth.users u where u.email = '$OWNER' on conflict (id) do nothing;"
  for m in "$@"; do
    echo "insert into public.circle_join_requests (circle_id, user_id, status, decided_at) select '$CID', u.id, 'approved', now() from auth.users u where u.email = '$m' on conflict do nothing;"
    echo "insert into public.circle_members (circle_id, user_id, role) select '$CID', u.id, 'member' from auth.users u where u.email = '$m' on conflict do nothing;"
  done
  echo "select 'HARNESS: circle members now ' || count(*) from public.circle_members where circle_id = '$CID';"
  echo "commit;"
} | docker exec -i "$C" psql -X -q -v ON_ERROR_STOP=1 -U supabase_admin -d postgres
