#!/usr/bin/env bash
# Two-account API verification against a LOCAL Supabase CLI stack (real GoTrue sessions, requests through Kong with
# the publishable key and each user's own JWT). Creates alex@/bea@/cam@verify.local style users, never prints tokens.
# Refuses any API URL that is not http://127.0.0.1:<port>, like scripts/local-two-accounts.sh.
#
# usage: scripts/two-account-api-check.sh <supabase-project-dir> [--markdown out.md]
#
# Needs: supabase CLI, docker (two harness steps run psql inside the stack's own db container), python3.
set -euo pipefail
PROJECT="${1:?usage: $0 <supabase-project-dir> [--markdown out.md]}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ENV="$(cd "$PROJECT" && supabase status -o env 2>/dev/null)"
API="$(printf '%s\n' "$ENV" | sed -n 's/^API_URL="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p')"
case "$API" in http://127.0.0.1:*) ;; *) echo "refusing: $API is not a local stack" >&2; exit 1 ;; esac
exec python3 -I "$HERE/two_account_api_check.py" "$@"
