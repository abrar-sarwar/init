#!/usr/bin/env bash
# HARNESS ONLY. One-off "time travel" for the end-to-end flow on YOUR OWN local Supabase CLI stack.
#
# Circle achievements legitimately need days that began >= 24 h after a commitment's creation, >= 3 kept days
# per member and, for the steady week, 7 steady days: impossible in real time. This script moves one
# commitment's created_at and start_day, and every member's joined_at (challenge and circle), back by N days,
# as the database OWNER (supabase_admin through `docker exec psql`), so the app's own sync can then contribute
# the earlier days. Nothing else is touched: no contribution, achievement, reward or cosmetic row is written here.
# Every use prints lines starting with `HARNESS:`.
#
# usage: scripts/e2e-time-travel.sh <supabase-project-dir> <commitment-id> <days>
#
# Refuses anything that is not a container of a local stack (its db port must be bound on this Mac and the
# project's API URL must be http://127.0.0.1). Never point it at a hosted project.
set -euo pipefail

PROJECT="${1:?usage: $0 <supabase-project-dir> <commitment-id> <days>}"
ID="${2:?commitment id}"
DAYS="${3:?days}"
case "$DAYS" in ''|*[!0-9]*) echo "refusing: days must be a positive integer" >&2; exit 1 ;; esac
[ "$DAYS" -ge 1 ] && [ "$DAYS" -le 60 ] || { echo "refusing: days must be 1...60" >&2; exit 1; }
case "$ID" in [0-9a-f]*-*-*-*-*) ;; *) echo "refusing: not a uuid" >&2; exit 1 ;; esac
printf '%s' "$ID" | grep -qE '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' || { echo "refusing: not a uuid" >&2; exit 1; }

PID="$(sed -n 's/^ *"project_id": *"\([^"]*\)".*/\1/p' "$PROJECT/supabase/config.jsonc" | head -1)"
[ -n "$PID" ] || { echo "refusing: no project_id in $PROJECT/supabase/config.jsonc" >&2; exit 1; }
API="$(cd "$PROJECT" && supabase status -o env 2>/dev/null | sed -n 's/^API_URL="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p')"
case "$API" in http://127.0.0.1:*) ;; *) echo "refusing: $API is not a local stack" >&2; exit 1 ;; esac
C="supabase_db_$PID"
case "$(docker port "$C" 5432 2>/dev/null | head -1)" in 0.0.0.0:*|127.0.0.1:*|"[::]:"*) ;; *) echo "refusing: $C is not a local db container" >&2; exit 1 ;; esac

echo "HARNESS: moving commitment $ID back by $DAYS day(s) on local stack $PID ($API). The app does everything else."
docker exec -i "$C" psql -X -q -v ON_ERROR_STOP=1 -U supabase_admin -d postgres <<SQL
begin;
-- end_day stays: the commitment must still be open for the app's contributions to be accepted.
update public.group_challenges set created_at = created_at - interval '$DAYS days', start_day = start_day - $DAYS where id = '$ID' and start_day is not null;
update public.challenge_members set joined_at = joined_at - interval '$DAYS days' where challenge_id = '$ID';
update public.circle_members set created_at = created_at - interval '$DAYS days'
  where circle_id = (select circle_id from public.group_challenges where id = '$ID');
select 'HARNESS: commitment start_day=' || start_day || ' end_day=' || end_day || ' created_at=' || created_at as moved from public.group_challenges where id = '$ID';
commit;
SQL
