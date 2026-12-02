#!/usr/bin/env bash
# Runs every supabase/tests/*.sql against the db container of a LOCAL Supabase CLI stack, WITHOUT
# resetting it (every test rolls back), and prints pass/fail per file. Unlike scripts/db-test.sh this
# keeps real GoTrue/storage schemas. Refuses containers whose db port is not bound locally.
# usage: scripts/db-test-stack.sh <db-container-name> [test.sql ...]
set -uo pipefail
cd "$(dirname "$0")/.."
C="${1:?usage: $0 <db-container> [tests...]}"; shift || true
case "$(docker port "$C" 5432 2>/dev/null | head -1)" in 0.0.0.0:*|127.0.0.1:*|"[::]:"*) ;; *) echo "refusing: $C not a local db container" >&2; exit 1 ;; esac
files=("$@"); [ ${#files[@]} -gt 0 ] || files=(supabase/tests/*.sql)
fail=0
for f in "${files[@]}"; do
  out="$(docker exec -i "$C" psql -X -q -v ON_ERROR_STOP=1 -U supabase_admin -d postgres <"$f" 2>&1)"; rc=$?
  checks="$(printf '%s\n' "$out" | grep -ciE 'NOTICE: +(pass|ok)|checks, all passed|^ *(pass|ok):' || true)"
  if [ $rc -eq 0 ] && ! printf '%s' "$out" | grep -qE 'ERROR|FAIL'; then echo "PASS  $(basename "$f")  (notice-lines=$checks)"
  else echo "FAIL  $(basename "$f")  rc=$rc"; printf '%s\n' "$out" | grep -E 'ERROR|FAIL|DETAIL|CONTEXT' | head -8; fail=1; fi
done
exit $fail
