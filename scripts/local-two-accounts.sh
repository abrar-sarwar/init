#!/usr/bin/env bash
# Creates two test accounts with finished profiles on a LOCAL Supabase stack, for verifying
# friends, presence, shared focus, challenges and messages across two simulators.
#
# usage: scripts/local-two-accounts.sh <supabase-project-dir>
#
# Uses only the public Auth API and the publishable key of the stack on this Mac. It refuses any
# URL that isn't 127.0.0.1. Never point it at a hosted project.
set -euo pipefail

PROJECT="${1:?usage: $0 <supabase-project-dir>}"
ENV="$(cd "$PROJECT" && supabase status -o env 2>/dev/null)"
API="$(printf '%s\n' "$ENV" | sed -n 's/^API_URL="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p')"
KEY="$(printf '%s\n' "$ENV" | sed -n 's/^PUBLISHABLE_KEY="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p')"
case "$API" in http://127.0.0.1:*) ;; *) echo "refusing: $API is not a local stack" >&2; exit 1 ;; esac
case "$KEY" in sb_publishable_*) ;; *) echo "refusing: expected a publishable key" >&2; exit 1 ;; esac

PASSWORD="local-verify-1"

account() { # email handle display-name
  local email="$1" handle="$2" name="$3" token user
  local response
  response="$(curl -s -X POST "$API/auth/v1/signup" -H "apikey: $KEY" -H "Content-Type: application/json" \
    --data "{\"email\":\"$email\",\"password\":\"$PASSWORD\"}")"
  token="$(printf '%s' "$response" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("access_token",""))')"
  if [ -z "$token" ]; then
    response="$(curl -s -X POST "$API/auth/v1/token?grant_type=password" -H "apikey: $KEY" -H "Content-Type: application/json" \
      --data "{\"email\":\"$email\",\"password\":\"$PASSWORD\"}")"
    token="$(printf '%s' "$response" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("access_token",""))')"
  fi
  user="$(printf '%s' "$response" | python3 -c 'import json,sys; print(json.load(sys.stdin)["user"]["id"])')"
  curl -s -X POST "$API/rest/v1/rpc/save_own_profile" -H "apikey: $KEY" -H "Authorization: Bearer $token" \
    -H "Content-Type: application/json" --data "{\"descriptor\":{\"id\":\"$user\",\"handle\":\"$handle\",\"displayName\":\"$name\",\"interests\":[\"education\",\"programming\"],\"participation\":\"withFriends\",\"onboardingCompletedAt\":\"2026-12-01T00:00:00Z\",\"showsMiloToOthers\":true}}" >/dev/null
  echo "$email ($handle) id=$user"
}

account "alex@verify.local" "alexverify" "Alex Verify"
account "bea@verify.local" "beaverify" "Bea Verify"
echo "password for both: $PASSWORD (local test stack only)"
