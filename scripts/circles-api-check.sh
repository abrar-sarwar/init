#!/usr/bin/env bash
# Shared-circle lifecycle (migration 0029) through the same calls the app's SupabaseCircleRepository makes, with real GoTrue
# sessions on a LOCAL Supabase CLI stack. Refuses any API URL that is not http://127.0.0.1:<port>.
#
# usage: scripts/circles-api-check.sh <supabase-project-dir> [--markdown out.md]
set -euo pipefail
PROJECT="${1:?usage: $0 <supabase-project-dir> [--markdown out.md]}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ENV="$(cd "$PROJECT" && supabase status -o env 2>/dev/null)"
API="$(printf '%s\n' "$ENV" | sed -n 's/^API_URL="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p')"
case "$API" in http://127.0.0.1:*) ;; *) echo "refusing: $API is not a local stack" >&2; exit 1 ;; esac
exec python3 -I "$HERE/circles-api-check.py" "$@"
